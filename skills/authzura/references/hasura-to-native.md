# Move the rules from Hasura mode to native mode

`mix authzura.native.convert` writes one native migration from the stored Hasura rules. The migration ends with a check that both sets of rules decide the same, and rolls back when they do not. Nothing changes for users until the instance's `source:` changes. Needs Authzura 0.2.0: see [upgrading.md](upgrading.md).

This is not the same job as retiring the server:

|                              | [leaving-hasura.md](leaving-hasura.md) | This page                                               |
| ---------------------------- | -------------------------------------- | ------------------------------------------------------- |
| The rules end up in          | `hdb_catalog`, as before               | The `authzura` schema                                   |
| The instance's `source:`     | Stays `{Authzura.Sources.Hasura, []}`  | Becomes `{Authzura.Sources.Native, prefix: "authzura"}` |
| Rules are changed with       | `Authzura.Migration`                   | `Authzura.Native.Migration`                             |
| Request filters              | Stay `_eq`                             | Become `eq`                                             |
| Tenant roles and assignments | Not available                          | Available afterwards                                    |
| The Hasura server            | Goes                                   | May run on. Authzura ignores its rules                  |

Neither needs the other. If the server only has to go, use leaving-hasura. A server that still answers clients enforces its own copy of the rules, which no longer follows the native ones.

## Contents

- [Order of the deploys](#order-of-the-deploys)
- [1. Prepare](#1-prepare)
- [2. Convert](#2-convert)
- [3. Compare while both exist](#3-compare-while-both-exist)
- [4. Switch](#4-switch)
- [5. Clean up](#5-clean-up)
- [Go back](#go-back)

## Order of the deploys

Never put two of these in one deploy. Each one holds before the next starts.

| Deploy      | Contains                                                     | Enforced rules |
| ----------- | ------------------------------------------------------------ | -------------- |
| 1. Prepare  | The native schema and its grants, on Authzura 0.2.0 or later | Hasura         |
| 2. Convert  | The conversion migration                                     | Hasura         |
| 3. Switch   | `source:`, `assignments: :claims`, native request filters    | Native         |
| 4. Clean up | The check line removed                                       | Native         |

Copy this list and tick it off as you go. The work spans several deploys.

```
- [ ] Rehearsed every step on a restored copy of production
- [ ] Deploy 1: schema and grants. `mix authzura.check --native` exits 0
- [ ] Rules frozen, and the output of `mix authzura.check --strict` saved
- [ ] Converted. Every `refused:`, `ignored:` and `not read:` line handled
- [ ] Deploy 2: conversion. Its check passed on every database
- [ ] `Authzura.Compare.run/2` reports no difference in production
- [ ] Deploy 3: `source:`, `assignments: :claims` and request filters together
- [ ] Every node ready, every important role verified, freeze lifted
- [ ] Deploy 4: check line removed, CI on the native checks
```

Do the whole list once on a restored copy of production. Running a migration against production needs the owner's approval each time.

A release image brings migrations and code together, and has no Mix. Run its migrations with the deploy login, before its first node starts:

```bash
bin/my_app eval 'Application.load(:my_app); Ecto.Migrator.with_repo(MyApp.Repo, &Ecto.Migrator.run(&1, :up, all: true))'
```

That is safe for images 1, 2 and 4, whose migrations change nothing for the running code. Image 3 may carry only the migration for an [`admin_role`](#4-switch), never the conversion. Run the Mix tasks on this page from a checkout, with the repo pointed at the database.

## 1. Prepare

1. Check the limits. The metadata, the native tables and the data must be in one repo. PostgreSQL 18 is required. One conversion moves one Hasura source.
2. Add `igniter`. See [setup.md](setup.md#dependencies).
3. Install the schema and grant the rights in its own migration. See [native-setup.md](native-setup.md#install-the-schema). Do not add a second instance or change `source:`.
4. Run `mix authzura.check --repo MyApp.Repo --native` with the application's login. It must exit 0. A `load failed:` line names a missing grant or table.

## 2. Convert

1. Freeze the rules until deploy 3 is out. Stop the console, `hasura metadata apply`, `mix authzura.metadata.apply` and rule migrations. Also stop changes to the foreign keys of tracked tables, and new columns on a table where a role has `"*"`. Deploy pending schema migrations first.
2. Save the output of `mix authzura.check --repo MyApp.Repo --strict`, and read every line.
3. Convert from the development environment, with the repo pointed at the database whose rules you keep. The task only reads the database.

   ```bash
   mix authzura.native.convert --repo MyApp.Repo
   ```

   It shows the migration and asks before it writes the file. `--yes` skips the question.
4. Read the output and the file. If the repo sets another `priv:` path, move the file there. Keep the role ids: every database must get the same ones.
5. Run the migration with the deploy login on each database.

| Option                  | Use                                                                                                            |
| ----------------------- | -------------------------------------------------------------------------------------------------------------- |
| `--prefix NAME`         | The native schema, if it is not `authzura`                                                                     |
| `--source NAME`         | The Hasura source. Required when the metadata holds several. Use the instance's `source_name:`, else `default` |
| `--accept-warning KIND` | Convert despite each warning of this kind. Repeat it for each kind                                             |

### What the output means

| Line        | Meaning                                                                                                         | Do                                        |
| ----------- | --------------------------------------------------------------------------------------------------------------- | ----------------------------------------- |
| `refused:`  | A rule has no equal native form. No file is written, and the exit code is 1                                     | Fix it as below, then convert again       |
| `ignored:`  | Hasura applies it and Authzura never did: computed field grants, subscription root fields, custom GraphQL names | Check that only GraphQL clients use it    |
| `not read:` | Not a permission rule: other sources, actions, remote schemas, remote relationships, event triggers             | Find it a new home before the server goes |

Fix a rule where it is owned: in Hasura, or, when migrations own the rules, with an [`Authzura.Migration` transition](hasura-policy.md#write-a-migration). Run that on every database, then convert again.

| `refused:` reason                   | Do                                                                                                                                   |
| ----------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------ |
| `denied`                            | Run `mix authzura.check` for the path and reason. A write that Authzura refuses counts too                                           |
| `table`, `function`, `relationship` | The database lacks it. Stop tracking it, or run the missing migration                                                                |
| `warning`                           | Fix it, or accept its kind as below                                                                                                  |
| `inherited_roles`                   | Remove them. Native mode has none                                                                                                    |
| `insert_columns`                    | List the columns of the insert permission. Hasura reads a missing list as all, native mode as none                                   |
| `role_name`                         | Rename the role to match `^[a-z][a-z0-9_]*$`, also in every session and token that carries it                                        |
| `unencodable`                       | Change the permission: a filter field named `and`, `or`, `not` or `exists`, a limit over 2147483647, or a value that `jsonb` changes |

`failed:` with a message that the stored document does not read back as it is stored is the `:inexact_document` error: shorten the number it holds.

`--accept-warning` takes the kind at the end of the `refused: warning` line, such as `computed_fields` (the setting is left out) or `unsupported_key_kind` (the relationship cannot be preloaded). It covers every warning of that kind, so read them all and get the owner's approval. It never accepts a denial.

### The generated check

The last line of the migration is `check_hasura_equivalence/1`, with the options of the conversion. If the rules differ, it raises `Authzura.Migration.Error` with kind `:not_equivalent`, lists up to 20 differences, and rolls everything back.

- Never delete the line to get past a refusal. Convert again from the right database, or fix the rules of this one.
- A new or CI database has to hold the same Hasura rules when the migration runs. If older migrations do not create them, the check fails there. Apply the metadata first: `mix ecto.migrate --to VERSION` up to the migration before it, then `mix authzura.metadata.apply`, then the rest.
- To convert again before the migration ran anywhere, delete the file first. The task refuses while a migration of that name exists.

## 3. Compare while both exist

Run this in the running application with `bin/my_app rpc`, or in a console. Pass the options of the check line: `prefix:`, `source_name:`, `accept_warnings:`.

```elixir
{:ok, report} = Authzura.Compare.run(MyApp.Repo, source_name: "default")
Enum.each(report.differences, &IO.puts(Authzura.Compare.line(&1)))
```

It only reads. Before the switch:

- `report.differences` must be `[]` on every database. The one exception is an [`admin_role`](#4-switch) you added. If the owner wants to ship with a difference left, ship the release without the switch: the comparison decides when. `{:error, reason}` means that nothing was compared.
- `{:error, :insufficient_privilege}` often means that the application's login may not read `hdb_catalog.hdb_version`, which Hasura mode does not need. Grant it `SELECT` there, or run the comparison with the deploy login.
- `mix authzura.check --repo MyApp.Repo --native` exits 0.
- Write the readable copy to an empty directory, read it and commit it. See [native-policy.md](native-policy.md#review-the-rules-in-files).

The comparison does not see `admin_role`, tenant roles, other sources, or the filters that callers send.

### Change a rule before the switch

Best is to wait. If it cannot wait, change both sides. The Hasura side is the one in force.

- **The conversion has not run anywhere:** change the rule in Hasura, delete the file, and convert again.
- **It has run, and migrations own the metadata:** generate both steps, which fills in `from:` from the database, and edit only `to:`.

  ```bash
  mix authzura.gen.metadata_migration viewer_loses_title --repo MyApp.Repo \
    --permission public.note:select:viewer
  mix authzura.gen.native_migration viewer_loses_title_native --repo MyApp.Repo \
    --permission viewer:public.note:select
  ```

  Put both in one migration, delete the other file, and repeat the check with exactly the options of the conversion's check line. With a custom schema, also pass `prefix:` to the native `transition/2`. Use full names, because both modules export `transition/1`.

  ```elixir
  defmodule MyApp.Repo.Migrations.ViewerLosesTitle do
    use Ecto.Migration

    alias Authzura.{Migration, Native}

    def change do
      Migration.transition([
        {{:permission, "default", {"public", "note"}, :select, "viewer"},
         from: %{
           "permission" => %{
             "columns" => ["id", "title"],
             "filter" => %{"org_id" => %{"_eq" => "X-Hasura-Org-Id"}}
           }
         },
         to: %{
           "permission" => %{
             "columns" => ["id"],
             "filter" => %{"org_id" => %{"_eq" => "X-Hasura-Org-Id"}}
           }
         }}
      ])

      Native.Migration.transition([
        {{:permission, "viewer", "public.note", :select},
         from: %{
           "columns" => ["id", "title"],
           "filter" => %{"v" => 1, "where" => %{"org_id" => %{"eq" => %{"session" => "org-id"}}}}
         },
         to: %{
           "columns" => ["id"],
           "filter" => %{"v" => 1, "where" => %{"org_id" => %{"eq" => %{"session" => "org-id"}}}}
         }}
      ])

      Native.Migration.check_hasura_equivalence(source_name: "default")
    end
  end
  ```

- **It has run, and Hasura owns the metadata:** change the rule in Hasura, then ship a native migration with the same change that ends with the check.

Then compare again. Do not switch while there is a difference.

## 4. Switch

Change the instance, and everything below, in one deploy:

```elixir
{Authzura,
 [
   name: MyApp.Authz,
   repo: MyApp.Repo,
   source: {Authzura.Sources.Native, prefix: "authzura"},
   assignments: :claims
 ] ++ Application.get_env(:my_app, MyApp.Authz, [])}
```

- **Sessions stay.** With `assignments: :claims` the role in the session names the system role, so `Authzura.Session.new/2` and `Authzura.JWT.verify/2` work as before, with the same `x-hasura-` variables. Without that option the default is `:table`, and every such session gets `:forbidden`.
- **Request filters change.** `all_input/4` and `scope_input/4` now take `eq`, not `_eq`. The old form returns `{:invalid_input, _}`. Search for `"_` in the maps your code builds, and translate what clients send with the [table of operators](native-policy.md#filter-syntax). Authzura accepts only one form per source. In this deploy, let your server translate the old form to the native one before it calls Authzura, and keep clients sending the old form. Change the clients after the last old node is gone and nobody expects to go back. Remove the translation when no old client is left. An empty `filter` map is an error: leave the key out.
- **Configuration.** Remove a `source:` override from every `config/*.exs`. `max_staleness: :infinity` raises in native mode. See [testing.md](testing.md#configuration).
- **Roles in results.** `Authzura.permission/3` and `Authzura.diagnostics/2` now give a role's UUID. Search for code that compares it with a name.
- **An `admin_role`.** Create a system role of that name, with a new id and no permissions, in a native migration after the conversion. Without it those sessions are denied. `Compare.run/2` then reports exactly this role, which is expected. Write the readable copy again. Add this role last: a `check_hasura_equivalence` that runs after it refuses because of it. For a rule change after that, leave the check out of the new migration and run `Compare.run/2` by hand.

Before the deploy, run the comparison once more. During a rolling deploy, old nodes enforce the Hasura rules and new ones the native rules, so keep the freeze until the last old node is gone.

Verify with each important role and two organizations: the reads return what they returned before, and `Authzura.status(MyApp.Authz)` shows `ready?: true` and `last_error: nil` on every node.

From now on change rules only with [native migrations](native-policy.md#change-a-role). An edit in Hasura changes nothing in Authzura.

Tell the team before the switch: the native rules hold fixed column lists, also where Hasura had `"*"`, and relationships hold fixed columns.

- A new column is readable only after a native migration grants it.
- Before you drop or rename a column, remove it from every rule, filter, preset and relationship that names it, in an earlier deploy. Otherwise the whole permission or relationship is denied.

### Assignments later

Stay on `:claims` as long as your own code decides the role. `assignments: :table` is a separate change. First grant every user their role with `Authzura.Assignments.grant/2`, using the role ids from the migration, and build sessions with `Authzura.Assignments.session/2`, which returns `{:error, :assignments_disabled}` in `:claims` mode. A user without a live assignment is refused. See [native-tenants.md](native-tenants.md).

## 5. Clean up

1. When every database with real rules has run the conversion, delete its `check_hasura_equivalence` line and the comment above it. Migrations that replay on an empty database need no Hasura rules after that. Remove the same line from later migrations that have it.
2. Move CI to `mix authzura.check --repo MyApp.Repo --native --strict` and `mix authzura.native.dump --repo MyApp.Repo --dir priv/policy --check`. An accepted warning such as `unsupported_key_kind` stays in native mode, and `--strict` then always exits 1. Leave `--strict` out in that case. Denied reads and writes still fail the check.
3. Leave `hdb_catalog` in place. Until the owner gives up the way back, it is the way back, and a Hasura server that still runs needs it. Older rule migrations also write to it when they replay. Dropping it is the owner's decision and their own step, never yours.

## Go back

If everybody gets `:forbidden` after the switch, run the [comparison](#3-compare-while-both-exist) in production. If it shows nothing but an added `admin_role`, the two sets of rules are equal: go back first, and debug afterwards. If it shows more, or only a few users are affected, check `assignments: :claims`, then follow [A role is denied](debugging.md#a-role-is-denied).

| When                                                                  | Do                                                                                                                                           |
| --------------------------------------------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------- |
| The task or the migration refused                                     | Nothing was written                                                                                                                          |
| The conversion ran, not switched                                      | Nothing: the native rules are unused. To remove them, roll the migration back while no instance reads them                                   |
| Switched, and `Compare.run/2` shows nothing but an added `admin_role` | Deploy the previous release, without the translation of filters. Clients must still send the old form, so restore them first if they changed |
| Switched, and rules changed since                                     | Bring the Hasura rules to the current state first, compare until only an added `admin_role` is left, then deploy the previous source         |
| Tenant roles or assignments are in use                                | Hasura mode cannot hold them, and the comparison does not show them. Decide with the owner what those users may do before you go back        |

- Always deploy the previous source first. Never roll back the conversion while an instance reads the native rules: every request is then denied.
- Going back with older Hasura rules opens access that was revoked since. Get the owner's approval.

Further reading: <https://hexdocs.pm/authzura/native.html#moving-from-the-hasura-source>
