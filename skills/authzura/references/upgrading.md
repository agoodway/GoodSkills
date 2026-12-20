# Upgrade Authzura

An upgrade never changes the mode. The instance keeps the `source:` it was configured with: an app on the Hasura source stays on it, and an app without `source:` stays on the native one. Moving the rules is a separate job: [hasura-to-native.md](hasura-to-native.md).

## Contents

- [Releases and schema](#releases-and-schema)
- [Find the current state](#find-the-current-state)
- [Steps for every upgrade](#steps-for-every-upgrade)
- [From 0.1.0 to 0.1.1](#from-010-to-011)
- [From 0.1.x to 0.2.0](#from-01x-to-020)
- [Verify](#verify)
- [Go back](#go-back)

## Releases and schema

| Release | Native schema | Migration needed from the previous release | Follow                             |
| ------- | ------------- | ------------------------------------------ | ---------------------------------- |
| 0.1.0   | V01           |                                            | [native-setup.md](native-setup.md) |
| 0.1.1   | V01           | None                                       | [0.1.0 to 0.1.1](#from-010-to-011) |
| 0.2.0   | V01           | None                                       | [0.1.x to 0.2.0](#from-01x-to-020) |

Hasura mode installs no schema of its own, in any release. For a release that is not in this table, read its `CHANGELOG.md` and the files in `deps/authzura/lib/authzura/native/schema/`.

## Find the current state

```bash
grep '"authzura"' mix.lock              # the resolved Hex version or Git ref
grep '@version "' deps/authzura/mix.exs # what is fetched
grep -rn 'Authzura.Sources\|{Authzura,' lib config
```

A path dependency has no `deps/authzura` and no lock entry. Read `mix.exs` at its path.

The last command finds the mode. Compare it with [the mode table](../SKILL.md#find-the-mode-first), and write it down.

In native mode, also read the installed schema version:

```sql
SELECT obj_description('authzura.roles'::regclass); -- 'Authzura version=1'
```

Use the schema from the source's `prefix:` if it is not `authzura`.

## Steps for every upgrade

1. Check that the target is published: `mix hex.info authzura`.
2. Save what the checks print now, on the old version: `mix authzura.check --repo MyApp.Repo --strict` in Hasura mode, `Authzura.diagnostics(MyApp.Authz)` in native mode.
3. Read the sections below between your version and the target. Make each search, and change the code it finds.
4. Set the requirement to the target, such as `{:authzura, "~> 0.2.0"}`. `"~> 0.1"` also allows 0.2.0, so a plain `mix deps.update` crosses that release. Three numbers stop it.
5. Run `mix deps.update authzura`. Read the diff of `mix.lock`: only Authzura should move, unless you want the rest.
6. Add a migration only if the table above asks for one: a new file that calls `Authzura.Native.Schema.up(version: N)`. Never edit the migration that installed the schema.
7. [Verify](#verify), then deploy. Without a schema change a rolling deploy is fine.

Do not combine an upgrade with a rule change or a change of `source:` in one deploy.

## From 0.1.0 to 0.1.1

Dependency: `{:authzura, "~> 0.1.1"}`. No migration.

| Change                                                                                                               | Search for                                        | Do                                                                                                                          |
| -------------------------------------------------------------------------------------------------------------------- | ------------------------------------------------- | --------------------------------------------------------------------------------------------------------------------------- |
| Native: missing tables give `:native_schema_not_installed` in `last_error` and from `reload/1`, not `Postgrex.Error` | `last_error`, `Authzura.reload`, `Postgrex.Error` | Match the new reason                                                                                                        |
| The log line for it names the fix                                                                                    | Alerts on `failed to load permissions`            | Run the install migration, or correct the source's `prefix:`                                                                |
| The release example in the guide passes `metadata:` to `Apply.run/2`                                                 | `Apply.run(` in code copied from the 0.1.0 guide  | If migrations own the rules, [pass the setting](hasura-policy.md#who-owns-the-rules). Without it, a release overwrites them |
| The test example in the guide no longer uses `:infinity`                                                             | `max_staleness: :infinity` with the native source | Use a finite time. See [testing.md](testing.md#configuration)                                                               |

## From 0.1.x to 0.2.0

Dependency: `{:authzura, "~> 0.2.0"}`. No migration: the native schema stays V01. From 0.1.0, also follow the section above.

| Change                                                                                                                         | Search for                                                                                                       | Do                                                                                                                    |
| ------------------------------------------------------------------------------------------------------------------------------ | ---------------------------------------------------------------------------------------------------------------- | --------------------------------------------------------------------------------------------------------------------- |
| Native: `Authzura.function_roles/2` returns role names, not UUIDs                                                              | `function_roles`                                                                                                 | Compare with names. Remove code that looks up an id                                                                   |
| `last_error` in `Authzura.status/1` names the PostgreSQL condition, not `Postgrex.Error`                                       | `last_error`, `Postgrex.Error`                                                                                   | Match the condition, an atom such as `:insufficient_privilege`. `:native_schema_not_installed` stays                  |
| Native: `Authzura.reload/1` and the `error_class` of `[:authzura, :load, :stop]` and `[:authzura, :reload, :stop]` name it too | `Authzura.reload`, `error_class`, dashboards and alerts                                                          | Match the same atoms. On the Hasura source, `reload/1` still returns the struct and `error_class` is `Postgrex.Error` |
| A native migration outside `read committed` is refused with `Authzura.Migration.Error`, kind `:isolation`                      | `default_transaction_isolation`, `SET TRANSACTION`, `isolation` in repo settings, migrations and migration tests | Use `read committed`, the PostgreSQL default, for the deploy login                                                    |
| The message of a refused native migration may end with the condition                                                           | Tests that compare the whole message                                                                             | Match `kind`                                                                                                          |
| `mix authzura.metadata.dump` refuses a directory that is a symbolic link or holds a `roles.json`                               | `authzura.metadata.dump` in CI and scripts                                                                       | Pass the real directory, one that holds no other `roles.json`                                                         |
| The last line of `mix authzura.check` adds `N writes denied` when there are any. The exit code does not change                 | Scripts that parse the output, and saved output from before                                                      | Take a new copy with 0.2.0 before you compare                                                                         |
| Native: a filter with an extremely small number no longer stops the whole load                                                 | `Authzura.diagnostics`                                                                                           | Look for a permission that now loads, or is denied on its own                                                         |

New, and optional:

- Native mode has a CI check: `mix authzura.check --native` and `mix authzura.native.dump --check`. See [testing.md](testing.md#check-the-rules-in-ci).
- `mix authzura.gen.native_migration` takes `--function` and `--function-permission`. See [native-policy.md](native-policy.md#change-a-role).
- `mix authzura.native.convert` and `Authzura.Compare.run/2` move Hasura rules to native ones. See [hasura-to-native.md](hasura-to-native.md). Finish the upgrade first.

## Verify

- `mix compile --warnings-as-errors` and the app's permission tests pass.
- Hasura mode: `mix authzura.check --repo MyApp.Repo --strict` lists the same `deny` and `warning` lines as before.
- Native mode: `mix authzura.check --repo MyApp.Repo --native` exits 0, and `Authzura.diagnostics(MyApp.Authz)` returns what it returned before.
- After the deploy, on each node: `Authzura.status(MyApp.Authz)` shows `ready?: true`, `fresh?: true` and `last_error: nil`.
- Read as each important role, with two organizations.

If an upgraded instance is suddenly not ready with `:native_schema_not_installed`, look at `source:` first. An app that enforces Hasura rules must still pass it. Do not install the native schema to make the error go away.

## Go back

0.2.0, 0.1.1 and 0.1.0 use the same schema and the same stored rules, so no data changes. Restore the old requirement and `mix.lock`, undo the code changes of step 3, and deploy.

Before you go back from 0.2.0:

- If the instance was switched to native rules since, that is another matter. See [hasura-to-native.md](hasura-to-native.md#go-back). The native source itself also works on 0.1.x.
- A migration that calls `check_hasura_equivalence` does not compile on 0.1.x. It must be out of the migrations directory, or without that line, before `mix ecto.migrate` runs there.
- Remove `--native` and `mix authzura.native.dump` from CI.

Never use `Authzura.Native.Schema.down/1` to undo an upgrade. It removes the rules.

Further reading: <https://hexdocs.pm/authzura/changelog.html>
