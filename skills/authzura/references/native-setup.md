# Set up native mode

Authzura keeps roles, rules and assignments in its own `authzura` schema. Do not use the `mix authzura.metadata.*` tasks or `Authzura.Migration`, and never run `mix authzura.check` without `--native`. Those are for Hasura mode. To bring the rules of an app in Hasura mode along, start at [hasura-to-native.md](hasura-to-native.md).

Add the dependency first. See [setup.md](setup.md#dependencies). PostgreSQL 18 is required.

## Contents

- [Three database logins](#three-database-logins)
- [Install the schema](#install-the-schema)
- [Grant rights on your own tables](#grant-rights-on-your-own-tables)
- [Configure the repos](#configure-the-repos)
- [Start the instances](#start-the-instances)

## Three database logins

| Login    | Used by                                     | May                                                 |
| -------- | ------------------------------------------- | --------------------------------------------------- |
| `deploy` | Migrations                                  | Own the schema and change system roles              |
| `web`    | The app's normal repo                       | Only read the `authzura` tables                     |
| `admin`  | A second repo, for role administration only | Also write tenant roles, assignments and audit rows |

Any login that can write these tables can also change system roles. The library's guard stops accidents, not attackers. So do not give the normal app login write access. Use the `admin` repo only in the code that manages roles.

If the app manages no tenant roles or assignments at runtime, you need no `admin` login.

## Install the schema

Create the logins outside the migration, also in development and CI. Run the migration as `deploy`, which needs `CREATE` on the database. It runs your other migrations too, so it must own the tables they change.

```elixir
defmodule MyApp.Repo.Migrations.InstallAuthzura do
  use Ecto.Migration

  def up do
    Authzura.Native.Schema.up(version: 1)

    execute "GRANT USAGE ON SCHEMA authzura TO web, admin"

    execute """
    GRANT SELECT ON authzura.roles, authzura.permissions, authzura.relationships,
      authzura.tracked_tables, authzura.tracked_functions, authzura.function_permissions,
      authzura.policy_versions, authzura.user_roles TO web, admin
    """

    execute """
    GRANT INSERT, UPDATE, DELETE ON authzura.roles, authzura.permissions, authzura.user_roles
      TO admin
    """

    execute "GRANT INSERT ON authzura.audit_events TO admin"
  end

  def down, do: Authzura.Native.Schema.down(version: 0)
end
```

- Always pass `version:`. Without it, the same migration installs something else after a library update. When a library release brings a new schema version, add a new migration for it.
- `down(version: 0)` refuses while roles, assignments or audit rows exist. `force: true` deletes them. Never use it in production.
- Keep this migration and every rule migration in its transaction, at `read committed`, PostgreSQL's default isolation level. Another level is refused. Do not set `@disable_ddl_transaction`.
- Give neither login `TRUNCATE`, or any right on `audit_events` beyond the one above.

## Grant rights on your own tables

`web` also needs normal rights on the tables of the app. If `deploy` creates a table, nobody else can read it. So grant them in the migration that creates the table:

```elixir
execute "GRANT SELECT, INSERT, UPDATE, DELETE ON public.note TO web"
execute "GRANT USAGE ON SEQUENCE public.note_id_seq TO web"
```

The second line is for integer ids, not for UUIDs. Give only the rights the app uses. `admin` needs no rights on your own tables.

## Configure the repos

```elixir
defmodule MyApp.AdminRepo do
  use Ecto.Repo, otp_app: :my_app, adapter: Ecto.Adapters.Postgres
end

defmodule MyApp.DeployRepo do
  use Ecto.Repo, otp_app: :my_app, adapter: Ecto.Adapters.Postgres
end
```

```elixir
# config/config.exs. Migrations run through DeployRepo, from the usual directory.
config :my_app, ecto_repos: [MyApp.DeployRepo]
config :my_app, MyApp.DeployRepo, priv: "priv/repo"

# config/runtime.exs, for production
config :my_app, MyApp.Repo, url: System.fetch_env!("DATABASE_URL")
config :my_app, MyApp.AdminRepo, url: System.fetch_env!("ADMIN_DATABASE_URL"), pool_size: 2

if url = System.get_env("DEPLOY_DATABASE_URL") do
  config :my_app, MyApp.DeployRepo, url: url
end
```

Set `DEPLOY_DATABASE_URL` only for the job that runs migrations or deletes old [audit events](native-tenants.md#audit-history). The running app must not have it, and `DeployRepo` is not in its supervision tree. In development and test, configure all three repos with the same database.

## Start the instances

```elixir
authz = fn name, repo ->
  [
    name: name,
    repo: repo,
    tenant_session_variables: ["x-authzura-org-id", "x-authzura-user-id"]
  ] ++ Application.get_env(:my_app, name, [])
end

children = [
  MyApp.Repo,
  MyApp.AdminRepo,
  {Authzura, authz.(MyApp.Authz, MyApp.Repo)},
  {Authzura, authz.(MyApp.AuthzAdmin, MyApp.AdminRepo)},
  MyAppWeb.Endpoint
]
```

- The native source is the default. Do not pass `source:`, except to name another repo or schema.
- Both instances must have the same `tenant_session_variables`.
- Requests use `MyApp.Authz`. Role administration uses `MyApp.AuthzAdmin`. A session works only with the instance that built it.
- Keep `max_staleness` finite. Native mode refuses `:infinity`.
- `config :my_app, MyApp.Authz, ...` adds options per environment, as [the tests](testing.md#configuration) need.

`Authzura.status(MyApp.Authz)` must show `ready?: true`. An empty policy is ready, and every role is refused until you add one. If it is not ready, look up `last_error` in [debugging.md](debugging.md#why-a-load-failed).

Next: [system roles](native-policy.md), then [assignments](native-tenants.md).

Further reading: <https://hexdocs.pm/authzura/native.html>, <https://hexdocs.pm/authzura/security.html#native-database-privileges>
