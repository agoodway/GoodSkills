# Errors, stale rules and denied roles

## What an error means

| Reason                                          | Cause                                                                      | Do                                                                                                     |
| ----------------------------------------------- | -------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------ |
| `:forbidden`                                    | No usable rule for this role, table and operation, or no live assignment   | Follow [A role is denied](#a-role-is-denied)                                                           |
| `:root_field_disabled`                          | The rule turns off this kind of read                                       | Use `get/4` if only reads by key are on, or change the rule                                            |
| `{:forbidden_columns, columns}`                 | A named column is not granted, or does not exist                           | Remove it. Grant it only if the role may read its values                                               |
| `{:missing_session_variable, name}`             | The session lacks it, or it was passed without a prefix and dropped        | Add it with its prefix: `x-authzura-` in native mode, else `x-hasura-`                                 |
| `{:invalid_session_value, name, reason}`        | The variable does not fit the column's type                                | Fix the value where the session is built                                                               |
| `{:invalid_session, :role_not_allowed, role}`   | The requested role is not in `allowed_roles`                               | Refuse the request                                                                                     |
| `{:invalid_session, :role_required, nil}`       | Native: the user has several live roles                                    | Ask which role, and pass `requested_role:`                                                             |
| `{:invalid_input, reason}`                      | The request's filter, sorting or id is malformed                           | Answer 400 and log the reason, which names the place                                                   |
| `{:unsupported_query, reason}`                  | Your query has a shape Authzura cannot limit                               | Look it up in `Authzura.Error`                                                                         |
| `{:unsupported_query, :preload_in_transaction}` | Preload inside your own transaction                                        | Move the read out. Or open a `REPEATABLE READ` transaction and pass `in_transaction: :trust_isolation` |
| `:not_ready`                                    | No rules loaded yet, wrong `instance:`, or a role load failed              | Look up `last_error` of `Authzura.status(MyApp.Authz)` [below](#why-a-load-failed)                     |
| `:stale_permissions`                            | No successful check within `max_staleness`                                 | The same: look up `last_error`, and fix the cause                                                      |
| `:stale`                                        | Native: `Authzura.Roles.update/2` or `delete/2` with an old `lock_version` | Load the role again and let the person decide                                                          |

The full list is in `deps/authzura/lib/authzura/error.ex`. A wrong option name raises `NimbleOptions.ValidationError`. The functions with `!` raise `Authzura.Error`, whose `reason` is one of the above. Use them only where a crash is the right answer.

## Why a load failed

`last_error` in `Authzura.status(MyApp.Authz)`, and the log line `failed to load permissions`, name the kind of error. They never hold a statement or a value.

| `last_error`                   | Cause                                                         | Do                                                                                                                              |
| ------------------------------ | ------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------- |
| `:native_schema_not_installed` | The instance reads native rules, and their tables are missing | If the app enforces Hasura rules, restore its `source:`. Otherwise run the install migration, or correct the source's `prefix:` |
| `:undefined_table`             | Hasura mode: this repo has no `hdb_catalog.hdb_metadata`      | Check the repo, and `repo:` in the source options                                                                               |
| `:insufficient_privilege`      | The login lacks a grant                                       | Grants for [native mode](native-setup.md#install-the-schema) and [Hasura mode](hasura-policy.md#database-privileges)            |
| `DBConnection.ConnectionError` | The database cannot be reached, or the pool is busy           | Check the connection                                                                                                            |

Other PostgreSQL conditions appear under their own name. Before 0.2.0 most of them read `Postgrex.Error`. The telemetry field `error_class` has the same names on the native source, and `Postgrex.Error` on the Hasura source.

## Answer the client

Answer `:forbidden` and `:root_field_disabled` like a missing page, so nobody learns what exists.

```elixir
defmodule MyAppWeb.AuthzError do
  import Plug.Conn

  def respond(conn, reason), do: conn |> send_resp(status(reason), "") |> halt()

  def status(reason) when reason in [:forbidden, :root_field_disabled], do: 404
  def status(reason) when reason in [:not_ready, :stale_permissions], do: 503
  def status({:invalid_session, :role_required, _}), do: 400
  def status({:invalid_session, _, _}), do: 403
  def status({:invalid_input, _}), do: 400
  def status({:forbidden_columns, _}), do: 400
  def status(%Ecto.Changeset{}), do: 422
  # The rest are mistakes in the server. Log the reason.
  def status(_reason), do: 500
end
```

Do not send the reason to the client. `:not_ready` and `:stale_permissions` may pass, so you may retry the same call a few times before you answer 503. Never answer an error with an unscoped read.

## A role is denied

Run these in order, in a console of the running app.

1. `Authzura.status(MyApp.Authz)`. `ready?` and `fresh?` must be true.
2. `session.role` and `session.vars`. Is it the role you expect? Native sessions hold the role's UUID. `vars["x-hasura-role"]` has the name, for a tenant role the name of its base.
3. `Authzura.permission(session, MyApp.Note, instance: MyApp.Authz)`. `{:ok, permission}` shows the filter, columns and limit in force for reads. For a write, call `Authzura.write_scope/4` with the operation.
4. If that is `{:error, :forbidden}`, look for a rule that was refused:

   ```elixir
   {:ok, found} = Authzura.diagnostics(MyApp.Authz)
   Enum.filter(found, &(&1.role in [session.role, nil]))
   ```

   An entry means the rule is stored and Authzura cannot enforce it. Its `path` and `reason` name the part to rewrite. `role: nil` is a fault in a relationship or function. A refused write rule in Hasura mode is a `:warning`. No entry means the table is not tracked, the role has no permission for this operation, or the permission is `backend_only`.
5. If the rule looks right and rows are missing, compare the session's values with the rows. `{:ok, []}` is a working rule that matches nothing.

In native mode `role` is the UUID, also where a claims session holds the name. For a tenant role, read with it once, then call `Authzura.diagnostics(MyApp.Authz, role: role_id)`. Before that read it returns `{:error, :not_ready}`.

## A change does not show

- Each node checks for changes every `poll_interval`. You need no deploy and no restart.
- `Authzura.reload(MyApp.Authz)` loads at once. It acts on the instance of the node that runs it, so with `poll_interval: nil` call it on every node.
- If a new version fails to load, the old rules stay in force until `max_staleness` passes. Then every read returns `:stale_permissions`. `status/1` shows the failure in `last_error`.
- A query from `scope/3` and a native session keep the state they were built with. Build both for each request.

Further reading: <https://hexdocs.pm/authzura/security.html>
