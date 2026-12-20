# Authzura

Install, query, change and debug Authzura permissions in Elixir/Phoenix applications. Authzura keeps its rules in its own PostgreSQL tables, or enforces existing Hasura metadata through an adapter.

## Install

```bash
npx skills add agoodway/GoodSkills --skill authzura -g
```

For a single project instead of every project:

```bash
npx skills add agoodway/GoodSkills --skill authzura
```

## Usage

```
/authzura help
```

## Subcommands

| Subcommand     | Purpose                                                          |
| -------------- | ---------------------------------------------------------------- |
| `setup`        | Add Authzura, with its own tables or beside Hasura               |
| `upgrade`      | Move to a newer Authzura version, or go back                     |
| `query`        | Build sessions, read and write with permissions, filter safely   |
| `permission`   | Add or change a role's rules with a migration                    |
| `roles`        | Manage tenant roles, assignments and audit history (native mode) |
| `leave-hasura` | Keep the permissions and retire the Hasura server                |
| `to-native`    | Convert the Hasura rules to native ones and switch               |
| `emergency`    | Close a permission leak in production                            |
| `debug`        | Explain an error, a denied role or stale rules                   |
| `test`         | Test permission rules in the application                         |
| `help`         | List the subcommands                                             |
