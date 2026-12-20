# Keep the rules, retire the Hasura server

The rules stay in `hdb_catalog.hdb_metadata`. Ecto migrations change them from now on, and the server goes. The instance keeps `source: {Authzura.Sources.Hasura, []}` for good: without it the app enforces the native rules instead. To move the rules into Authzura's own tables, follow [hasura-to-native.md](hasura-to-native.md), not this page. Follow the steps in order and stop at the first refusal.

## Contents

- [Before you start](#before-you-start)
- [Steps 1 to 5: only read production](#steps-1-to-5-only-read-production)
- [Step 6: switch](#step-6-switch)
- [Step 7: verify](#step-7-verify)
- [A fresh database](#a-fresh-database)
- [Rollback](#rollback)

## Before you start

Ask the owner about what disappears with the server. Authzura replaces only its permissions.

- GraphQL clients that still call it.
- Actions, event triggers, cron triggers, remote schemas and custom types. Convert and the baseline refuse a database that stores them, so move them first.
- Inherited roles, and a second source with tables or functions. Both are refused.
- `hdb_catalog` in another database than the data. Migrations cannot use it.

Then prepare:

1. Add `igniter` and `yaml_elixir`. See [setup.md](setup.md#dependencies).
2. Export the directory from the production server with `hasura metadata export`. Do not trust the copy in the repository. Compare the two in Git: each difference is a change that someone made outside it.
3. Save the stored row as exact text, outside the repository. It may hold secrets.

   ```bash
   PSQL_HISTORY=/dev/null psql "$DATABASE_URL" -At \
     -c "SELECT metadata FROM hdb_catalog.hdb_metadata WHERE id = 1" -o row.json
   ```

   Do not use `pg_dump` for this copy. It doubles backslashes.
4. Do the whole list once on a restored copy of production. Then do it on production.

## Steps 1 to 5: only read production

Run these from the development environment with the repo pointed at production. Hasura keeps running. None of them writes to the database.

| Step       | Command                                                                                        | Done when                                                   |
| ---------- | ---------------------------------------------------------------------------------------------- | ----------------------------------------------------------- |
| 1. Read    | `mix authzura.metadata.dump --repo MyApp.Repo --dir priv/metadata`                             | You read every file and every `not covered:` line           |
| 2. Dry run | `mix authzura.metadata.apply --repo MyApp.Repo --dir hasura/metadata --dry-run --allow-denied` | It prints `unchanged at resource_version N`                 |
| 3. Check   | `mix authzura.check --repo MyApp.Repo --strict`                                                | You read every line. Save the output                        |
| 4. Convert | `mix authzura.metadata.convert --repo MyApp.Repo --dir hasura/metadata`                        | It wrote a migration named `..._authzura_metadata_baseline` |
| 5. Edit    | Change the baseline as below                                                                   | `create:` comes from configuration                          |

- Step 2 without `--dry-run` overwrites the live permissions. If it reports changes, the directory is wrong. Export it again, or correct the directory. Never apply it.
- Convert refuses while a `deny` from step 3 remains. Fix it in Hasura, export again and repeat from step 1. A `warning` on a write rule does not stop the move, but Authzura denies that write.
- Look for secrets in the dumped files before you commit them. The dump does not recognise all of them.

Keep the generated list as it is. Change only the end of the call, from `])` to:

```elixir
    ], create: Application.get_env(:my_app, :create_metadata, false))
```

```elixir
# config/dev.exs and config/test.exs only. Never config.exs, prod.exs or runtime.exs.
config :my_app, create_metadata: true
```

With `create: false` the baseline writes nothing. It passes only when the stored rules equal the list. With `create: true`, a production command that reaches an empty or wrong database would install rules there instead of refusing.

## Step 6: switch

1. Set `config :authzura, metadata: :migrations` in `config/config.exs`. From now on the `apply` and `convert` tasks refuse. A release that calls `Apply.run/2` must [pass the setting](hasura-policy.md#who-owns-the-rules), or stop calling it.
2. Build the release with this setting and the baseline.
3. Check what production resolves. This must print `false`:

   ```bash
   bin/my_app eval 'Application.load(:my_app); IO.inspect(Application.get_env(:my_app, :create_metadata, false))'
   ```

4. Stop Hasura, and every job that applies its metadata or migrations.
5. Note both values: `SELECT resource_version, md5(metadata::text) FROM hdb_catalog.hdb_metadata;` Then save `row.json` again. The first copy lacks every rule you fixed since.
6. `MIX_ENV=prod mix ecto.migrations` must list the baseline as the only pending one, because the next command runs them all. Run it in the production environment, with the release's migrate command or `MIX_ENV=prod mix ecto.migrate`. Never use the development shell: it has `create_metadata: true`. The log must say `metadata already matches the baseline`. A warning about denials or a second source blocks every later rule migration until it is fixed.
7. Run the query of point 5 again. Both values must be the same.

## Step 7: verify

- `mix authzura.check --repo MyApp.Repo --strict` prints what step 3 printed.
- `mix authzura.metadata.dump --repo MyApp.Repo --dir priv/metadata --check` prints `unchanged`.
- Read as each important role, with two organizations.

Then leave Hasura stopped for an agreed time. If some client still needs it, you may start it again, but nobody may edit permissions in it. Remove the server, its secrets and the `hasura/` directory last. Keep the `hdb_catalog` schema for good.

Hasura's own SQL migrations for tables need a new home too. A new database must get its tables from Ecto migrations that are older than the baseline.

## A fresh database

Run `mix ecto.create` and `mix ecto.migrate`. With `create_metadata: true` the baseline builds the catalog and writes the rules. No Hasura is needed. The tables must exist first, because the baseline checks the rules against them.

`the database stores no metadata` means that `create_metadata` is not `true` in this environment. Set it only for databases you build from nothing.

## Rollback

| When                                             | Do                                                                                                                           |
| ------------------------------------------------ | ---------------------------------------------------------------------------------------------------------------------------- |
| Before step 6                                    | Nothing was written. Drop the branch                                                                                         |
| The baseline refused                             | Nothing was written, and it is not recorded. Start Hasura, remove the `metadata: :migrations` setting, and go back to step 2 |
| After the baseline, before any later rule change | The row is unchanged. Start Hasura and deploy the previous code. The baseline cannot be rolled back, and need not be         |
| After later rule migrations                      | [Undo them](#undo-later-rule-migrations), then as above                                                                      |

### Undo later rule migrations

List what ran with `MIX_ENV=prod mix ecto.migrations`. A bare `mix ecto.rollback` undoes the newest migration, whatever it is. If every migration after the baseline changes only rules, use `MIX_ENV=prod mix ecto.rollback --to VERSION` with the oldest of them, never the baseline. If schema changes lie between, write a new migration that sets the old rules. Each `from:` that comes back may reopen a rule, so get the owner's approval. Only if neither is possible, restore the saved row.

### Restore the saved row

This is the last resort on the way back to Hasura, and the one case where you write the row by hand. It brings back every rule as it was when you saved `row.json`. A rule that was made stricter since then is open again, at once, in every running node. So compare first, and get the owner's approval.

1. Keep Hasura stopped, and stop every deploy that runs migrations.
2. Note the current `N` and `MD5`: `SELECT resource_version, md5(metadata::text) FROM hdb_catalog.hdb_metadata;`
3. Save the current row as `current.json`, with the command that made `row.json`. `printf %s "$(cat current.json)" | md5` (`md5sum` on Linux) must give `MD5`. If not, the row changed: go back to point 2. Compare: `diff <(jq -S . row.json) <(jq -S . current.json)`. If a rule was made stricter in between, stop: write a migration instead.
4. Run `jq empty row.json`. It must print nothing. `SHOW log_statement` must give `none` or `ddl`, and `SHOW log_min_duration_statement` must give `-1`. Otherwise the server log may keep the secrets in the row.
5. Save this as `restore.sql`, next to `row.json`:

   ```sql
   \set ON_ERROR_STOP on
   \set saved `cat row.json`
   BEGIN;
   WITH u AS (
     UPDATE hdb_catalog.hdb_metadata
        SET metadata = :'saved'::json, resource_version = resource_version + 1
      WHERE id = 1 AND resource_version = :version AND md5(metadata::text) = :'digest'
     RETURNING 1)
   SELECT count(*) = 1 AS ok FROM u \gset
   \if :ok
     COMMIT;
   \else
     ROLLBACK;
     \echo refused: the row changed since you read it
   \endif
   ```

6. Run it once on a restored copy, then on production with the deploy login:

   ```bash
   PSQL_HISTORY=/dev/null psql "$DATABASE_URL" -v version=N -v digest=MD5 -f restore.sql
   ```

The `WHERE` clause is the guard. The row is written only if it is still the one you compared. The last line of the output must be `COMMIT`. After `refused`, nothing was written, although the exit code is 0. Find out who wrote, then start again at point 2.

Then check:

- `resource_version` is `N + 1`, and `md5(metadata::text)` equals `printf %s "$(cat row.json)" | md5`.
- `mix authzura.check --repo MyApp.Repo --strict` prints what step 3 printed.
- Each important role, with two organizations, sees only its own rows.

Only then start Hasura and deploy the previous code. Ecto still lists the later rule migrations as run, although their changes are gone.

Next rule changes: [hasura-policy.md](hasura-policy.md#write-a-migration).

Further reading, with every refusal: <https://hexdocs.pm/authzura/metadata-migrations.html>
