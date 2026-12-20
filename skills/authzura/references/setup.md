# Set up an instance

For native mode, do [native-setup.md](native-setup.md) first. It installs the schema, then comes back to the options below.

## Requirements

- Elixir 1.19 or later.
- PostgreSQL 18. It is the only version the library is tested on, and native mode needs it.
- In Hasura mode, catalog version 48, which Hasura v2.50 and v2.51 write.

## Dependencies

```elixir
{:authzura, "~> 0.2.0"},
# Only for Authzura.JWT:
{:jose, "~> 1.11"},
# Only for the migration generators and mix authzura.native.convert:
{:igniter, "~> 0.8", only: [:dev, :test]},
# Only to read a Hasura metadata directory (apply, convert):
{:yaml_elixir, "~> 2.12"}
```

For an app that already has Authzura, see [upgrading.md](upgrading.md).

If you add `jose` or `igniter` after Authzura was compiled, its optional modules and tasks are missing. Rebuild it: `mix deps.clean authzura --build && mix deps.compile authzura`.

## Supervision

Start the instance after the repo it reads through. In Hasura mode, add `source: {Authzura.Sources.Hasura, []}` to its options.

```elixir
children = [
  MyApp.Repo,
  {Authzura,
   [name: MyApp.Authz, repo: MyApp.Repo] ++ Application.get_env(:my_app, MyApp.Authz, [])},
  MyAppWeb.Endpoint
]
```

Pass `instance: MyApp.Authz` to every call. Without it a call goes to the instance named `Authzura`: `{:error, :not_ready}` if there is none, other rules if there is one. `status/1`, `diagnostics/1` and `reload/1` take the instance as their argument instead.

Until the first load finishes, every read returns `{:error, :not_ready}`. Check with `Authzura.status(MyApp.Authz)`: `ready?` and `fresh?` must be true.

## Options

| Option                     | Default                 | Use                                                                                          |
| -------------------------- | ----------------------- | -------------------------------------------------------------------------------------------- |
| `source`                   | the native source       | `{Authzura.Sources.Hasura, []}` for Hasura mode                                              |
| `poll_interval`            | `5_000`                 | Milliseconds between checks for changed rules. `nil` turns polling off                       |
| `max_staleness`            | `60_000`                | After this time without a check, reads return `:stale_permissions`                           |
| `default_prefix`           | `"public"`              | Schema for a query that names none                                                           |
| `tenant_session_variables` | `[]`                    | Native: variables a tenant role's own filter may use                                         |
| `assignments`              | `:table` in native mode | `:claims` when your own code decides the role                                                |
| `admin_role`               | `nil`                   | A role that bypasses read rules. Leave it unset                                              |
| `input_index_pushdown`     | `false`                 | Lets request filters on equality use an index. The response time can then reveal hidden rows |

The rest, with their types, are in `deps/authzura/lib/authzura/options.ex`. Never derive an option from request data.

Do not raise `max_staleness` or turn polling off in production. A revoked permission would keep working for that long. With `poll_interval: nil` and a finite `max_staleness`, reads also stop after that time unless you call `Authzura.reload/1` on a timer.

## Beside a running Hasura

Nothing is installed in the database. Authzura reads the same metadata row Hasura uses, and loads each change Hasura applies within `poll_interval`.

1. Start the instance with `source: {Authzura.Sources.Hasura, []}`. Without it the instance reads the `authzura` schema: it never gets ready, or, if that schema exists, it enforces other rules.
2. Give the application's database login `USAGE` on schema `hdb_catalog` and `SELECT` on `hdb_catalog.hdb_metadata`.
3. If `hdb_catalog` is in another database, name its repo: `source: {Authzura.Sources.Hasura, repo: MyApp.MetadataRepo}`.
4. List what Authzura cannot enforce: `mix authzura.check --repo MyApp.Repo --strict`. Add `--metadata-repo MyApp.MetadataRepo` for a separate database. Read every line. See [hasura-policy.md](hasura-policy.md#check-the-rules).
5. Run the same command in CI against a migrated database.

Keep changing rules the way you do now. To change them with migrations and retire the server, see [leaving-hasura.md](leaving-hasura.md). To move them to native mode, see [hasura-to-native.md](hasura-to-native.md).

Further reading: <https://hexdocs.pm/authzura/configuration.html>, <https://hexdocs.pm/authzura/compatibility.html>
