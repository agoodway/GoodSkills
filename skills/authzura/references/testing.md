# Test permissions in the app

Test each role with rows of two organizations, and assert what it must not see. A test with rows of one organization also passes when the rule filters nothing.

## Contents

- [Configuration](#configuration)
- [A permission test](#a-permission-test)
- [What the sandbox breaks](#what-the-sandbox-breaks)
- [Check the rules in CI](#check-the-rules-in-ci)

## Configuration

The instance checks for changes in its own process, which owns no sandbox connection. Turn polling off in `config/test.exs`:

```elixir
# Native mode. :infinity raises here, so use a time longer than the test run.
config :my_app, MyApp.Authz, poll_interval: nil, max_staleness: 3_600_000
config :my_app, MyApp.AuthzAdmin, poll_interval: nil, max_staleness: 3_600_000
```

```elixir
# Hasura mode
config :my_app, MyApp.Authz,
  source: {Authzura.Sources.Hasura, []},
  poll_interval: nil,
  max_staleness: :infinity
```

This works only if the supervision tree reads it, as in [native-setup.md](native-setup.md#start-the-instances) and [setup.md](setup.md#supervision).

The rules must be in the test database before the app starts. Put them in migrations, and let the `test` alias run `ecto.migrate`.

## A permission test

```elixir
defmodule MyApp.NotePermissionTest do
  use ExUnit.Case, async: true

  alias Ecto.Adapters.SQL.Sandbox
  alias MyApp.{Note, Repo}

  setup do
    :ok = Sandbox.checkout(Repo)
  end

  test "a member sees only its own organization" do
    Repo.insert!(%Note{title: "mine", org_id: "o1"})
    Repo.insert!(%Note{title: "theirs", org_id: "o2"})

    {:ok, session} =
      Authzura.Assignments.system_session(MyApp.Authz,
        role: "member",
        vars: %{"x-authzura-org-id" => "o1"}
      )

    assert {:ok, [%{title: "mine"} = row]} =
             Authzura.all(Note, session, instance: MyApp.Authz)

    refute Map.has_key?(row, :body)
  end
end
```

In Hasura mode, build the session with `Authzura.Session.new(%{"x-hasura-org-id" => "o1"}, requested_role: "member")`.

## What the sandbox breaks

The sandbox runs the test in one `READ COMMITTED` transaction. Some calls need another level.

| In the test                                         | Without a change                                            | Use                                                                                         |
| --------------------------------------------------- | ----------------------------------------------------------- | ------------------------------------------------------------------------------------------- |
| `preload:`, or `Authzura.reload/1`                  | `SET TRANSACTION ISOLATION LEVEL must be called before ...` | `Sandbox.start_owner!(Repo, shared: true, isolation: "REPEATABLE READ")` and `async: false` |
| `Authzura.Roles.create/2`, then a read as that role | `:not_ready`, or `{:invalid_role, _}` at `REPEATABLE READ`  | No sandbox transaction: `:auto` mode for both repos, `async: false`, and clean up           |

```elixir
defmodule MyApp.TenantRoleTest do
  use ExUnit.Case, async: false

  import Ecto.Query

  alias Authzura.{Assignments, Roles}
  alias Ecto.Adapters.SQL.Sandbox
  alias MyApp.{AdminRepo, Note, Repo}

  @member "8f3b8a52-6c0e-4c61-9d2a-3a5f0b7e1c11"

  setup do
    tenant = "t#{System.unique_integer([:positive])}"
    who = [tenant: tenant, subject: {"user", "u1"}]
    for repo <- [Repo, AdminRepo], do: Sandbox.mode(repo, :auto)

    # Also runs when the test fails. Nothing here is rolled back.
    on_exit(fn ->
      Repo.delete_all(from n in Note, where: n.org_id == ^tenant)
      {:ok, _} = Assignments.revoke_subject(MyApp.AuthzAdmin, who ++ [actor: "test"])
      for repo <- [Repo, AdminRepo], do: Sandbox.mode(repo, :manual)
    end)

    {:ok, tenant: tenant, who: who}
  end

  test "a tenant role reads only its columns", %{tenant: tenant, who: who} do
    Repo.insert!(%Note{title: "mine", org_id: tenant})

    {:ok, role} =
      Roles.create(MyApp.AuthzAdmin,
        tenant: tenant,
        base: "member",
        name: "titles",
        actor: "test",
        permissions: [%{table: {"public", "note"}, operation: :select, columns: ["title"]}]
      )

    on_exit(fn ->
      {:ok, _} = Roles.delete(MyApp.AuthzAdmin, id: role.id, tenant: tenant, actor: "test")
    end)

    {:ok, _} = Assignments.grant(MyApp.AuthzAdmin, who ++ [role: @member, actor: "test"])
    {:ok, _} = Assignments.grant(MyApp.AuthzAdmin, who ++ [role: role.id, actor: "test"])

    {:ok, session} =
      Assignments.session(
        MyApp.Authz,
        who ++ [requested_role: "titles", vars: %{"x-authzura-org-id" => tenant}]
      )

    # == and not a pattern: a map pattern would also match extra columns.
    assert Authzura.all(Note, session, instance: MyApp.Authz) == {:ok, [%{title: "mine"}]}
  end
end
```

## Check the rules in CI

- Native mode: `mix authzura.check --repo MyApp.Repo --native --strict` against a migrated database, and `mix authzura.native.dump --repo MyApp.Repo --dir priv/policy --check` if the app keeps the [readable copy](native-policy.md#review-the-rules-in-files). They cover system roles, not tenant roles. Before 0.2.0 neither exists: assert `{:ok, []} = Authzura.diagnostics(MyApp.Authz)` in a test.
- Hasura mode: `mix authzura.check --repo MyApp.Repo --strict` against a migrated database. After the switch to migrations, also `mix authzura.metadata.dump --repo MyApp.Repo --dir priv/metadata --check`.

Further reading: <https://hexdocs.pm/authzura/configuration.html#testing>
