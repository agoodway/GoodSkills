# Test permissions in the app

Test each role with rows of two organizations, and assert what it must not see. A test with rows of one organization passes with no rule at all.

## Configuration

The instance checks for changes in its own process, which owns no sandbox connection. Turn polling off in `config/test.exs`:

```elixir
# Hasura mode
config :my_app, MyApp.Authz, poll_interval: nil, max_staleness: :infinity
```

```elixir
# Native mode. :infinity raises here, so use a time longer than the test run.
config :my_app, MyApp.Authz, poll_interval: nil, max_staleness: 3_600_000
```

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

  test "a viewer sees only its own organization" do
    Repo.insert!(%Note{title: "mine", org_id: "o1"})
    Repo.insert!(%Note{title: "theirs", org_id: "o2"})

    {:ok, session} =
      Authzura.Session.new(%{"x-hasura-org-id" => "o1"}, requested_role: "viewer")

    assert {:ok, [%{title: "mine"} = row]} =
             Authzura.all(Note, session, instance: MyApp.Authz)

    refute Map.has_key?(row, :body)
  end
end
```

In native mode, replace the session with a `grant` and `Authzura.Assignments.session/2`, as in the next sample.

## What the sandbox breaks

The sandbox runs the test in one `READ COMMITTED` transaction. Some calls need another level.

| In the test                                         | Without a change                                            | Use                                                                                         |
| --------------------------------------------------- | ----------------------------------------------------------- | ------------------------------------------------------------------------------------------- |
| `preload:`, or `Authzura.reload/1`                  | `SET TRANSACTION ISOLATION LEVEL must be called before ...` | `Sandbox.start_owner!(Repo, shared: true, isolation: "REPEATABLE READ")` and `async: false` |
| `Authzura.Roles.create/2`, then a read as that role | `:not_ready`, or `:invalid_role` at `REPEATABLE READ`       | No sandbox transaction: `Sandbox.mode(Repo, :auto)`, `async: false`, and clean up           |

```elixir
defmodule MyApp.TenantRoleTest do
  use ExUnit.Case, async: false

  alias Authzura.{Assignments, Roles}
  alias Ecto.Adapters.SQL.Sandbox
  alias MyApp.{Note, Repo}

  @member "8f3b8a52-6c0e-4c61-9d2a-3a5f0b7e1c11"

  setup do
    Sandbox.mode(Repo, :auto)
    on_exit(fn -> Sandbox.mode(Repo, :manual) end)
    {:ok, tenant: "t#{System.unique_integer([:positive])}"}
  end

  test "a tenant role reads only its columns", %{tenant: tenant} do
    note = Repo.insert!(%Note{title: "mine", org_id: tenant})
    who = [tenant: tenant, subject: {"user", "u1"}]

    {:ok, role} =
      Roles.create(MyApp.Authz,
        tenant: tenant,
        base: "member",
        name: "titles",
        actor: "test",
        permissions: [%{table: {"public", "note"}, operation: :select, columns: ["title"]}]
      )

    {:ok, _} = Assignments.grant(MyApp.Authz, who ++ [role: @member, actor: "test"])
    {:ok, _} = Assignments.grant(MyApp.Authz, who ++ [role: role.id, actor: "test"])

    {:ok, session} =
      Assignments.session(
        MyApp.Authz,
        who ++ [requested_role: "titles", vars: %{"x-authzura-org-id" => tenant}]
      )

    assert {:ok, [%{title: "mine"}]} = Authzura.all(Note, session, instance: MyApp.Authz)

    {:ok, _} = Roles.delete(MyApp.Authz, id: role.id, tenant: tenant, actor: "test")
    {:ok, _} = Assignments.revoke_subject(MyApp.Authz, who ++ [actor: "test"])
    Repo.delete!(note)
  end
end
```

## Check the rules in CI

- Hasura mode: `mix authzura.check --repo MyApp.Repo --strict` against a migrated database. After the switch to migrations, also `mix authzura.metadata.dump --repo MyApp.Repo --dir priv/metadata --check`.
- Native mode has no check task. Assert `{:ok, []} = Authzura.diagnostics(MyApp.Authz)` in a test.

Further reading: <https://hexdocs.pm/authzura/configuration.html#testing>
