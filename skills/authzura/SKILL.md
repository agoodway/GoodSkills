---
name: authzura
description: "Use when an Elixir/Phoenix app uses or is to get Authzura for row and column permissions on Ecto reads and writes: installing or upgrading it; adding or changing its roles, permissions, tenant roles or role assignments by migration or at runtime; passing request filters or sorting through it; leaking or missing rows for an Authzura role; Authzura errors such as :stale_permissions, :forbidden_columns or Authzura.Migration.Error; testing its permission rules; enforcing existing Hasura permissions through its adapter, retiring a Hasura server while keeping them, or converting Hasura rules to native ones; or invoking `/authzura`."
---

# Authzura

Authzura enforces per-role row and column permissions on Ecto queries. It reads the rules from PostgreSQL: its own `authzura` schema, or, through the Hasura adapter, Hasura's metadata. It returns or runs a limited query. It does not log users in, and it never writes your data.

These references were checked against Authzura 0.2.0. For an older version, see [upgrading](references/upgrading.md). Read the installed version in `mix.lock` and confirm any function, option or task in `deps/authzura/lib` before you rely on it. The guides are not in the package. They are at <https://hexdocs.pm/authzura>.

## Find the mode first

Look at the `{Authzura, ...}` child in the supervision tree.

| What you see                                                                | Mode                        | Rules are changed with                                              |
| --------------------------------------------------------------------------- | --------------------------- | ------------------------------------------------------------------- |
| No `source:`, or `source: {Authzura.Sources.Native, ...}`                   | Native, the default         | `Authzura.Native.Migration`, and `Authzura.Roles` at runtime        |
| `source: {Authzura.Sources.Hasura, ...}`                                    | Hasura, Hasura owns them    | Hasura's metadata workflow                                          |
| The same, and `config :authzura, metadata: :migrations`                     | Hasura, migrations own them | `Authzura.Migration`                                                |
| A Hasura source, and a migration `..._convert_hasura_permissions_to_native` | Hasura, until the switch    | both sides: see [the move](references/hasura-to-native.md)          |
| No child yet                                                                | Native                      | start at [native setup](references/native-setup.md)                 |
| No child yet, and the app must keep the rules in `hdb_catalog`              | Hasura                      | start at [the adapter](references/setup.md#beside-a-running-hasura) |

The two modes differ in filter syntax, migration module and session building. Never carry a sample from one into the other.

## Route the request

Read only the references needed for the request:

| Request                                                             | Reference                                                        |
| ------------------------------------------------------------------- | ---------------------------------------------------------------- |
| `setup`: schema, database logins, instances                         | [references/native-setup.md](references/native-setup.md)         |
| `setup`: dependencies, instance options, the Hasura adapter         | [references/setup.md](references/setup.md)                       |
| `upgrade`: a newer Authzura version, what changes, going back       | [references/upgrading.md](references/upgrading.md)               |
| `permission`: system roles, filters, dropping a role, readable copy | [references/native-policy.md](references/native-policy.md)       |
| `roles`: tenant roles, assignments, expiry, sessions, audit         | [references/native-tenants.md](references/native-tenants.md)     |
| `query`: sessions, JWT, reads, request filters, writes, functions   | [references/querying.md](references/querying.md)                 |
| `debug`: error reasons, HTTP answers, stale rules, a denied role    | [references/debugging.md](references/debugging.md)               |
| `test`: permission tests in the app, SQL sandbox                    | [references/testing.md](references/testing.md)                   |
| `emergency`: a rule leaks rows in production now                    | [references/emergency.md](references/emergency.md)               |
| `permission` in Hasura mode: metadata migrations, checks, refusals  | [references/hasura-policy.md](references/hasura-policy.md)       |
| `leave-hasura`: keep the rules in `hdb_catalog`, retire the server  | [references/leaving-hasura.md](references/leaving-hasura.md)     |
| `to-native`: convert the Hasura rules and switch to native mode     | [references/hasura-to-native.md](references/hasura-to-native.md) |

For `/authzura help` or an unknown or missing subcommand, list: `setup`, `upgrade`, `query`, `permission`, `roles`, `leave-hasura`, `to-native`, `emergency`, `debug`, `test`, `help`. Then follow the matching reference.

## Non-negotiable safety rules

- Scoping is the last step. Never add `where`, `or_where`, `join`, `select_merge` or `exclude` to a query that `scope/3` returned.
- Filters, sorting and paging from a request or an LLM go through `all_input/4` or `scope_input/4`, never into your own `where` or `order_by`.
- Never keep a scoped query for a later request.
- On any error, return an error. You may retry `:not_ready` and `:stale_permissions` first. Never fall back to an unscoped `Repo` read.
- Build a session only from values your server verified, and build it for each request.
- Change rules with a migration or the public API. You may read `hdb_catalog.hdb_metadata` and the `authzura` tables with SQL, but never write them by hand. The one exception is the guarded SQL in [leaving-hasura](references/leaving-hasura.md#restore-the-saved-row).
- Generate a migration's `from:` value from the live database. Never type what you think is stored.
- Never run `mix authzura.metadata.apply` without `--dry-run` against a database whose rules you are adopting.
- Never drop the `hdb_catalog` schema. In Hasura mode it holds the rules, also after the Hasura server is gone.
- Never change `source:` from Hasura to native until the conversion migration has run on that database and `Authzura.Compare.run/2` reports no difference there but an `admin_role` you added. Never delete its `check_hasura_equivalence` line to get past a refusal.
- Never roll back the conversion while an instance reads the native rules. Deploy the previous source first.
- Never set `authzura.system_write` in application code or by hand in SQL.
- Keep `admin_role` unset unless the owner asks for a role that bypasses every read rule and may call every tracked function. Never take an instance option from a request.
- Running a migration against production needs the owner's explicit approval.

$ARGUMENTS
