# Authzura

Install, query, change and debug Authzura permissions in Elixir/Phoenix applications, with Hasura's metadata or standalone.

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
| `setup`        | Add Authzura beside Hasura or standalone                         |
| `query`        | Build sessions, read and write with permissions, filter safely   |
| `permission`   | Add or change a role's rules with a migration                    |
| `roles`        | Manage tenant roles, assignments and audit history (native mode) |
| `leave-hasura` | Keep the permissions and retire the Hasura server                |
| `emergency`    | Close a permission leak in production                            |
| `debug`        | Explain an error, a denied role or stale rules                   |
| `test`         | Test permission rules in the application                         |
| `help`         | List the subcommands                                             |
