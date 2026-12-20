# Tenant roles, assignments and sessions

Authzura stores and enforces them. Your app decides who may manage them. Before every write on this page, check that the caller administers this tenant. Take the tenant from their verified login, never from the request.

Writes use the instance with write access, here `MyApp.AuthzAdmin`. See [native-setup.md](native-setup.md#three-database-logins).

## Contents

- [Assign a role](#assign-a-role)
- [Build the session](#build-the-session)
- [Let a customer define a role](#let-a-customer-define-a-role)
- [Audit history](#audit-history)

## Assign a role

```elixir
Authzura.Assignments.grant(MyApp.AuthzAdmin,
  tenant: "o1",
  subject: {"user", "u1"},
  role: "8f3b8a52-6c0e-4c61-9d2a-3a5f0b7e1c11",
  expires_at: ~U[2027-01-01 00:00:00Z],
  actor: "admin-7",
  reason: "Contract until the end of 2026"
)
```

- `role:` is a UUID. A name returns `:forbidden`.
- `expires_at` is the first moment without the role. Leave it out for no expiry. A second `grant` replaces it.
- `tenant`, the subject id and `actor` are strings. Use ids that are never given to another person, so no email addresses.
- `grant` accepts any system role, and `Authzura.Roles.create/2` any `base:`, also one with more rights than the caller has. Keep a list in your app of the system roles an administrator may hand out. Refuse the rest in both calls, and refuse to assign or edit a tenant role built on one of them.

`Authzura.Assignments.revoke/2` takes `tenant:`, `subject:` and `role:`. `revoke_subject/2` removes all roles of a subject in one `tenant:`, or in every tenant if you leave that out. Call it when you delete a user. `list_for_subject/2` and `list_for_role/2` each need a `tenant:`, and also return expired rows.

To write in the same transaction as your own change, pass `multi:` with an `Ecto.Multi`. The call then returns the multi, and you run it through the repo of that instance.

## Build the session

```elixir
defmodule MyAppWeb.AuthzSession do
  import Plug.Conn

  def init(opts), do: opts

  # Runs after your login plug, which sets both assigns from verified values.
  def call(%{assigns: %{current_user: user, current_org_id: org_id}} = conn, _opts) do
    result =
      Authzura.Assignments.session(MyApp.Authz,
        tenant: org_id,
        subject: {"user", user.id},
        requested_role: conn |> get_req_header("x-role") |> List.first(),
        vars: %{"x-authzura-org-id" => org_id, "x-authzura-user-id" => user.id}
      )

    case result do
      {:ok, session} -> assign(conn, :authz, session)
      {:error, reason} -> MyAppWeb.AuthzError.respond(conn, reason)
    end
  end
end
```

`MyAppWeb.AuthzError` is in [debugging.md](debugging.md#answer-the-client).

- Call it for each request, and for each LiveView event that reads or writes. Expiry and revocation are checked only here.
- The tenant is not a variable. If a rule reads the organization, pass it in `vars` as well, from the same verified value.
- Names in `vars` need the prefix `x-authzura-` or `x-hasura-`. `%{"org-id" => ...}` is dropped without an error, although the rule itself says `"org-id"`.
- `requested_role` may be `nil`, a name or a UUID, and is safe to take from the request. It only selects among the user's own live roles.

| Result                                              | Meaning                                                                                                            |
| --------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------ |
| `{:ok, session}`                                    | One role was selected                                                                                              |
| `{:error, {:invalid_session, :role_required, nil}}` | Several live roles and none requested. Show `list_for_subject/2` without the expired rows, and let the user choose |
| `{:error, :forbidden}`                              | No live assignment, or the requested role is not one of them                                                       |

In the default `assignments: :table` mode a session from `Authzura.Session.new/2` is refused with `:forbidden`. For a background job use `Authzura.Assignments.system_session(MyApp.Authz, role: "member", vars: %{"x-authzura-org-id" => org_id})`.

Then read as in [querying.md](querying.md#choose-the-function).

## Let a customer define a role

A tenant role narrows one system role, its base. It can never allow more.

```elixir
{:ok, %{id: role_id, lock_version: 1}} =
  Authzura.Roles.create(MyApp.AuthzAdmin,
    tenant: "o1",
    base: "member",
    name: "reviewer",
    actor: "admin-7",
    permissions: [
      %{
        table: {"public", "note"},
        operation: :select,
        columns: ["id", "title"],
        filter: %{"v" => 1, "where" => %{"title" => %{"ilike" => "%review%"}}},
        row_limit: 100
      }
    ]
  )
```

Then assign `role_id` with `grant`, in the same tenant.

| The role may                                         | The role may not                                                       |
| ---------------------------------------------------- | ---------------------------------------------------------------------- |
| Leave out tables, operations and columns             | Use an operation the base lacks, or write where the base cannot select |
| Add a `filter` or `check` on top of the base's       | Filter on a column the base cannot select                              |
| Lower the `row_limit`                                | Use relationships, `exists` or regular expressions in a filter         |
| Compare with variables in `tenant_session_variables` | Use other variables, `presets`, `backend_only` or database functions   |

A refused definition returns `{:error, {:invalid_role, diagnostics}}`. The `reason` of each diagnostic says why, such as `:not_in_base` or `:write_requires_base_select`.

Your app must handle:

- **The name.** It must match `^[a-z][a-z0-9_]*$`, be new in this tenant, and not be a system role's name. All three give the same `reason`, `:invalid_role`. Store the label "Reviewer" in your own table, because Authzura has no field for it.
- **Columns the base lacks.** They are saved without an error and have no effect, until a migration adds the column to the base: then the tenant role has it too. Refuse them before you save. `Authzura.Roles.describe(MyApp.AuthzAdmin, base: "member")` gives the columns for `:select` only. `copy_from_base/2` below gives them for each operation. Review the tenant roles before you widen a base.
- **Two people editing.** `Authzura.Roles.update/2` takes `id:`, `tenant:`, `lock_version:`, `name:` and `permissions:`. The list replaces all permissions. `{:error, :stale}` means someone else saved first.
- **The list of roles.** There is no function that lists a tenant's roles. Keep the returned ids in your own table.

`Authzura.Roles.copy_from_base/2` returns `{:ok, permissions, warnings}` to start from. Show the warnings: they name limits that the copy does not repeat. `Authzura.Roles.delete/2` also removes the role's assignments. Always pass `tenant:` to `update/2` and `delete/2`, so an id of another tenant returns `:forbidden`.

## Audit history

Every write on this page also writes to `authzura.audit_events`, in the same transaction. Pass `actor:` and `reason:` each time. Delete old events in a maintenance job that starts [`MyApp.DeployRepo`](native-setup.md#configure-the-repos):

```elixir
Authzura.Native.Audit.prune(MyApp.AuthzAdmin,
  repo: MyApp.DeployRepo,
  before: ~U[2026-01-01 00:00:00Z]
)
```

Further reading: <https://hexdocs.pm/authzura/native.html>
