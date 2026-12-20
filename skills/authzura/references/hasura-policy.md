# Change rules in Hasura mode

## Contents

- [Who owns the rules](#who-owns-the-rules)
- [Check the rules](#check-the-rules)
- [Write a migration](#write-a-migration)
- [Addresses](#addresses)
- [What can share a migration](#what-can-share-a-migration)
- [Refusals](#refusals)
- [Database privileges](#database-privileges)

## Who owns the rules

| Configuration                                | Change rules with                                                                                                                                                            |
| -------------------------------------------- | ---------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| No `metadata: :migrations`, Hasura runs      | Hasura's console or CLI, as before                                                                                                                                           |
| No `metadata: :migrations`, no Hasura server | The metadata directory and `mix authzura.metadata.apply --repo MyApp.Repo --dir hasura/metadata`. Use `--dry-run` first. In a release: `Authzura.Sources.Hasura.Apply.run/2` |
| `config :authzura, metadata: :migrations`    | Migrations, as below. `apply` refuses, and nobody may edit in the console                                                                                                    |

`apply` replaces the whole stored metadata, so what the directory lacks is removed. Read every `removed` and `widened` line of the dry run. `Apply.run/2` does not read the configuration: pass `metadata: Application.get_env(:authzura, :metadata)`, or it overwrites rules that migrations own.

To move to migrations, follow [leaving-hasura.md](leaving-hasura.md). To move the rules to native mode, follow [hasura-to-native.md](hasura-to-native.md). Between its conversion and the switch, make each change [on both sides](hasura-to-native.md#change-a-rule-before-the-switch).

## Check the rules

```bash
mix authzura.check --repo MyApp.Repo --strict
```

- `deny ...` is a read permission, relationship or function grant that Authzura refuses when a role uses it.
- `warning ...` on `insert`, `update` or `delete` is a write rule it cannot enforce, such as `validate_input`. Authzura denies that write. Hasura still applies the rule.
- The exit code is 1 for a `deny`, and with `--strict` also for a warning. `--repo` is required.

## Write a migration

1. Generate it. The flags take `table:operation:role`.

   ```bash
   mix authzura.gen.metadata_migration note_viewer_select --repo MyApp.Repo \
     --permission public.note:select:viewer \
     --permission public.note:select:editor
   ```

   `from:` is the stored value, `to:` is a copy to edit. For a rule that does not exist, both are `:absent`.
2. Edit only `to:`. Keep every key you do not mean to change.
3. Run `mix ecto.migrate`, `mix ecto.rollback`, `mix ecto.migrate` on a development database.
4. Write the readable copy again and commit it with the migration: `mix authzura.metadata.dump --repo MyApp.Repo --dir priv/metadata`. Never edit those files by hand. They change no rule. The directory must not be a symbolic link, nor hold a native dump. Look for secrets in the dump and in the migration before you commit: the tasks do not recognise all of them.

This gives `viewer` a new permission and gives `editor` one more column:

```elixir
defmodule MyApp.Repo.Migrations.NoteViewerSelect do
  use Ecto.Migration

  import Authzura.Migration

  def change do
    transition([
      {{:permission, "default", {"public", "note"}, :select, "viewer"},
       from: :absent,
       to: %{
         "permission" => %{
           "columns" => ["id", "title", "org_id"],
           "filter" => %{"org_id" => %{"_eq" => "X-Hasura-Org-Id"}},
           "limit" => 100
         }
       }},
      {{:permission, "default", {"public", "note"}, :select, "editor"},
       from: %{
         "permission" => %{
           "columns" => ["id", "org_id", "title"],
           "filter" => %{"org_id" => %{"_eq" => "X-Hasura-Org-Id"}}
         }
       },
       to: %{
         "permission" => %{
           "columns" => ["id", "org_id", "title", "body"],
           "filter" => %{"org_id" => %{"_eq" => "X-Hasura-Org-Id"}}
         }
       }}
    ])
  end
end
```

- `"default"` is the source name. It must be the configured one: `config :authzura, metadata_source: "default"`.
- Migrating up checks `from:` and writes `to:`. Rolling back checks `to:` and writes `from:`.
- `transition/1` validates the whole result against the database, in the migration's transaction. One denied permission anywhere refuses it.
- The change takes effect without a deploy or a reload.

## Addresses

| Address                                          | Generator flag                   | `to:` holds                                                  |
| ------------------------------------------------ | -------------------------------- | ------------------------------------------------------------ |
| `{:table, source, table}`                        | `--table s.t`                    | Table settings. `%{}` tracks the table                       |
| `{:permission, source, table, operation, role}`  | `--permission s.t:op:role`       | `%{"permission" => %{...}}`                                  |
| `{:relationship, source, table, kind, name}`     | `--relationship s.t:object:name` | `%{"using" => ...}`. The kind is `:object` or `:array`       |
| `{:function, source, function}`                  | `--function s.f`                 | Function settings                                            |
| `{:function_permission, source, function, role}` | `--function-permission s.f:role` | `%{}`. Also give `at:`, its place in the list, starting at 0 |

| Operation | Keys inside `"permission"`                                              |
| --------- | ----------------------------------------------------------------------- |
| `:select` | `columns`, `filter`, `limit`, `allow_aggregations`, `query_root_fields` |
| `:insert` | `columns`, `check`, `set`, `backend_only`                               |
| `:update` | `columns`, `filter`, `check`, `set`, `backend_only`                     |
| `:delete` | `filter`, `backend_only`                                                |

A new table needs its `{:table, ...}` step before its permissions. To remove a table with all that depends on it, generate with `--drop`. A drop never cascades by itself. Rewrite or drop by hand each permission the generator warns about.

## What can share a migration

| Together with a permission change       | Result                                                                                                                |
| --------------------------------------- | --------------------------------------------------------------------------------------------------------------------- |
| `create table`, `add column`            | Works. Write the schema change first. A rollback undoes the permission first                                          |
| `create index(..., concurrently: true)` | Refused. It needs `@disable_ddl_transaction true`, and permission steps need the transaction. Use two migration files |
| Changes that are only valid together    | Put them in one `transition/1`                                                                                        |

## Refusals

A refused migration writes nothing. Fix the cause. Never change the stored row to make it pass.

| `Authzura.Migration.Error`                    | Meaning                                                                                 | Do                                                                             |
| --------------------------------------------- | --------------------------------------------------------------------------------------- | ------------------------------------------------------------------------------ |
| `:mismatch`                                   | The stored value is not `from:`. Someone changed it elsewhere                           | Find out who and why, then generate the migration again                        |
| `:denied`                                     | Some permission cannot be enforced. The message names it                                | Rewrite it. Old denials must all be cleared in this same `transition/1`        |
| `:has_dependents`                             | The drop leaves permissions or relationships behind                                     | Generate with `--drop`, and fix the permissions it warns about                 |
| `:missing_parent`                             | The table is not tracked, or the database holds no metadata                             | Add the table step, or check that this is the right database                   |
| `:no_transaction`                             | `@disable_ddl_transaction true`                                                         | Split the migration                                                            |
| `:invalid_value`                              | A key Authzura does not know, often a typing mistake                                    | Correct it                                                                     |
| `:unvalidated_source`, `:unvalidated_sources` | Another source is addressed, or also holds tables or functions                          | Migrations support one source with content                                     |
| `:catalog`                                    | Another process holds or changed the row, or the catalog is foreign, partial or damaged | For another writer, stop it and run again. Otherwise stop and read the message |

One case needs a manual edit: a stored row that Authzura refuses to read at all. Follow "Repairing a stored row by hand" in the guide below, on a restored copy first. Its SQL is the one in [leaving-hasura.md](leaving-hasura.md#restore-the-saved-row), with a corrected copy of the row as the file.

## Database privileges

| Login       | Needs on `hdb_catalog`                                                                                                                                            |
| ----------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Application | `USAGE`, and `SELECT` on `hdb_metadata`                                                                                                                           |
| Migrations  | `USAGE`; `SELECT`, `INSERT`, `UPDATE` on `hdb_metadata` and `hdb_schema_notifications`; `SELECT`, `UPDATE` on `hdb_version`; `CREATE` only to build a new catalog |

Whoever can write `hdb_metadata` sets every permission. Do not give that to the application's login.

Further reading: <https://hexdocs.pm/authzura/metadata-migrations.html>, <https://hexdocs.pm/authzura/metadata-apply.html>
