# Errors, stale rules and denied roles

## What an error means

| Reason                                          | Cause                                                                      | Do                                                                                                     |
| ----------------------------------------------- | -------------------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------ |
| `:forbidden`                                    | No usable rule for this role, table and operation, or no live assignment   | Follow [A role is denied](#a-role-is-denied)                                                           |
| `:root_field_disabled`                          | The rule turns off this kind of read                                       | Use `get/4` if only reads by key are on, or change the rule                                            |
| `{:forbidden_columns, columns}`                 | A named column is not granted, or does not exist                           | Remove it from the request, or grant it                                                                |
| `{:missing_session_variable, name}`             | The session lacks it, or it was passed without a prefix and dropped        | Add it with its `x-hasura-` prefix (native also takes `x-authzura-`)                                   |
| `{:invalid_session_value, name, reason}`        | The variable does not fit the column's type                                | Fix the value where the session is built                                                               |
| `{:invalid_session, :role_not_allowed, role}`   | The requested role is not in `allowed_roles`                               | Refuse the request                                                                                     |
| `{:invalid_session, :role_required, nil}`       | Native: the user has several live roles                                    | Ask which role, and pass `requested_role:`                                                             |
| `{:invalid_input, reason}`                      | The request's filter, sorting or id is malformed                           | Answer 400 and log the reason, which names the place                                                   |
| `{:unsupported_query, reason}`                  | Your query has a shape Authzura cannot limit                               | Look it up in `Authzura.Error`                                                                         |
| `{:unsupported_query, :preload_in_transaction}` | Preload inside your own transaction                                        | Move the read out. Or open a `REPEATABLE READ` transaction and pass `in_transaction: :trust_isolation` |
| `:not_ready`                                    | No rules loaded yet, wrong `instance:`, or a role load failed              | `Authzura.status(MyApp.Authz)`                                                                         |
| `:stale_permissions`                            | No successful check within `max_staleness`                                 | Read `last_error` in the status and fix the database access                                            |
| `:stale`                                        | Native: `Authzura.Roles.update/2` or `delete/2` with an old `lock_version` | Load the role again and let the person decide                                                          |

The full list is in `deps/authzura/lib/authzura/error.ex`. A wrong option name raises `NimbleOptions.ValidationError`. The functions with `!` raise `Authzura.Error`, whose `reason` is one of the above. Use them only where a crash is the right answer.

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
3. `Authzura.permission(session, MyApp.Note, instance: MyApp.Authz)`. `{:ok, permission}` shows the filter, columns and limit in force.
4. If that is `{:error, :forbidden}`, look for a rule that was refused:

   ```elixir
   {:ok, found} = Authzura.diagnostics(MyApp.Authz)
   Enum.filter(found, &(&1.severity == :deny and &1.role == "viewer"))
   ```

   An entry means the rule is stored and Authzura cannot enforce it. Its `path` and `reason` name the part to rewrite. No entry means there is no rule: the table is not tracked, or the role has no permission for this operation.
5. If the rule looks right and rows are missing, compare the session's values with the rows. `{:ok, []}` is a working rule that matches nothing.

For a native tenant role, pass its UUID: `Authzura.diagnostics(MyApp.Authz, role: role_id)`.

## A change does not show

- Each node checks for changes every `poll_interval`. You need no deploy and no restart.
- `Authzura.reload(MyApp.Authz)` loads at once. It acts on the instance of the node that runs it, so with `poll_interval: nil` call it on every node.
- If a new version fails to load, the old rules stay in force until `max_staleness` passes. Then every read returns `:stale_permissions`. `status/1` shows the failure in `last_error`.
- A query from `scope/3` and a native session keep the state they were built with. Build both for each request.

Further reading: <https://hexdocs.pm/authzura/security.html>
