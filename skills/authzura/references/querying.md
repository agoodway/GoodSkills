# Query with permissions

Sessions and request filters differ between the modes. The calls that read and write are the same.

## Contents

- [Build a session](#build-a-session)
- [Choose the function](#choose-the-function)
- [Filters and sorting from the request](#filters-and-sorting-from-the-request)
- [Read and write in one context module](#read-and-write-in-one-context-module)
- [Writes](#writes)
- [Database functions](#database-functions)
- [filter_rows](#filter_rows)

## Build a session

A session is one role and its variables. Roles are never merged.

| Mode                           | Build it with                                                                                                                                                                                                 |
| ------------------------------ | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Native, `assignments: :table`  | `Authzura.Assignments.session/2`, see [native-tenants.md](native-tenants.md#build-the-session)                                                                                                                |
| Native, background job         | `Authzura.Assignments.system_session/2`                                                                                                                                                                       |
| Native, `assignments: :claims` | `Authzura.Session.new/2` or `Authzura.JWT.verify/2`, from verified claims. Pass a system role's name, or to `new/2` a tenant role's UUID with its `tenant:`. Names with `x-authzura-` need `aliases: :native` |
| Hasura, from your own login    | `Authzura.Session.new/2`                                                                                                                                                                                      |
| Hasura, from a JWT             | `Authzura.JWT.verify/2`                                                                                                                                                                                       |

```elixir
# Hasura mode
Authzura.Session.new(
  %{"x-hasura-user-id" => user.id, "x-hasura-org-id" => user.org_id},
  allowed_roles: user.roles,
  default_role: "viewer",
  requested_role: requested_role
)
```

- It returns `{:ok, session}` or `{:error, reason}`. A role outside the list is an error to answer, not to match away.
- Always pass `allowed_roles` as a list. Without it, or with `nil`, any requested role is accepted. `[]` refuses every role.
- Values must be strings.
- A variable name must start with `x-hasura-`, or in native mode also `x-authzura-`. Any other name, such as `org-id`, is dropped without an error. A rule that needs it then fails with `{:missing_session_variable, name}`.

```elixir
Authzura.JWT.verify(token,
  key: secret,
  algorithms: ["HS256"],
  issuer: "https://login.example.com",
  audience: "my_app"
)
```

It returns `{:ok, session}` or `{:error, reason}`. Answer an error with 401. An HMAC secret needs at least 32 bytes. A bad token never becomes an anonymous session. For native mode with `assignments: :table` pass `mode: :identity`: it returns the verified claims, from which you take the subject and the tenant.

## Choose the function

| You need                                       | Use                                             |
| ---------------------------------------------- | ----------------------------------------------- |
| Rows, with conditions your own code wrote      | `all/3`, `one/3`                                |
| One row by primary key                         | `get/4`                                         |
| Rows, with filters or sorting from the request | `all_input/4`                                   |
| The query itself, to run it or count it        | `scope/3`, or `scope_input/4` for request input |
| To insert, update or delete                    | `write_scope/4`                                 |
| To call a tracked database function            | `authorize_function/3`, then call it yourself   |
| To know which columns a role sees              | `allowed_columns/3`, `validate_columns/4`       |
| To build the final SQL in your own query layer | `filter_rows/3`, see [below](#filter_rows)      |

Every function takes `instance:`. Each one returns an `{:ok, _}` or `{:error, reason}` tuple, except that `authorize_function/3` and `validate_columns/4` return `:ok` on success, and `filter_rows/3` returns `{:ok, query, permission}`.

The arguments of `scope/3` are the query, the session and the options, in this order. It has no operation argument, and it returns a tuple, so it cannot be piped into `Repo.all`:

```elixir
{:ok, query} = Authzura.scope(query, session, instance: MyApp.Authz)
```

To run the read at once, use `all/3`:

```elixir
import Ecto.Query

MyApp.Note
|> where([n], n.pinned)
|> order_by([n], desc: n.inserted_at, desc: n.id)
|> Authzura.all(session, instance: MyApp.Authz, columns: [:id, :title], preload: ["tags"])
```

- Put every condition before the Authzura call. `scope(...) |> or_where(...)` turns the rule into `(rule AND yours) OR other` and shows other tenants' rows.
- Conditions you write are trusted. They may use columns the role cannot see, and PostgreSQL may run them on hidden rows. So never put a value from the request in them: errors and timing can reveal those rows.
- Build the query for each request. A scoped query keeps the rule it was built with.
- Authzura does not limit tables you `join`. Read related rows with `preload:`, which takes the names of relationships in the rules, not Ecto associations.
- Rows are maps with the permitted columns, not structs.
- A hidden row reads as a missing row: `get/4` returns `{:ok, nil}`.
- Run a `scope_input/4` query with `Repo.all(query, query_cache: false)`, under a database statement timeout of your own. The limit on slow patterns works only in `all_input/4`.

## Filters and sorting from the request

`all_input/4` takes a schema or table name and one map. Keys: `columns`, `filter`, `order_by`, `limit`, `offset`, `preload`. Leave a key out, or set it to `nil`, when you have no value. An empty `filter` map is an error in native mode.

```elixir
# Native mode
%{
  "filter" => %{"and" => [%{"project_id" => %{"eq" => 7}}, %{"title" => %{"ilike" => "a%"}}]},
  "order_by" => [%{"inserted_at" => "desc"}, %{"id" => "desc"}],
  "limit" => 50
}

# Hasura mode: other operators, the same order_by
%{
  "filter" => %{"_and" => [%{"project_id" => %{"_eq" => 7}}, %{"title" => %{"_ilike" => "a%"}}]},
  "order_by" => [%{"inserted_at" => "desc"}, %{"id" => "desc"}],
  "limit" => 50
}
```

- Build this map yourself, as in the module below. In a map passed on from the request, `columns` and `preload` replace your own options, and only the rule's row limit, if it has one, caps `limit`.

- `order_by` is a list of maps with one column each. The direction is `asc` or `desc`, and may end in `_nulls_first` or `_nulls_last`. End your own default with a unique column.
- More operators, side by side, are in [native-policy.md](native-policy.md#filter-syntax). A request filter may not use session variables, relationships or `exists`.
- For "this or that", put `or` (Hasura: `_or`) inside the filter. It stays behind the rule, unlike an `or_where` after `scope/3`.

Three things go wrong here:

- **Types.** A URL parameter is a string. `"7"` is an invalid literal for an integer column, in a filter and in `get/4`. Cast ids first. UUID strings need no cast.
- **Query-string maps.** `filter[done][eq]=true` gives the string `"true"` and loses lists. Take `filter` and `order` as JSON text.
- **Columns.** Every column named in `filter` or `order_by` must be one the role may select, also those your own code adds. Otherwise the answer is `{:forbidden_columns, columns}`. Choose another column. Grant it only if the role may read its values: default reads then return it too.

## Read and write in one context module

The module is written for native mode. In Hasura mode only `list/3` differs: write `_eq` for `eq` and `_and` for `and`. Clients then send `filter={"title":{"_ilike":"a%"}}`. The role must be allowed to select `id`, `project_id` and `inserted_at`, which `list/3` uses itself.

```elixir
defmodule MyApp.Notes do
  import Ecto.Query

  alias MyApp.{Note, Repo}

  @newest_first [%{"inserted_at" => "desc"}, %{"id" => "desc"}]

  # GET /projects/7/notes?filter={"title":{"ilike":"a%"}}&order=[{"title":"asc"}]
  def list(session, project_id, params) do
    with {:ok, project_id} <- id(project_id),
         {:ok, filter} <- json(params["filter"], nil),
         {:ok, order_by} <- json(params["order"], @newest_first) do
      project = %{"project_id" => %{"eq" => project_id}}

      request = %{
        "filter" => if(filter, do: %{"and" => [project, filter]}, else: project),
        "order_by" => order_by,
        "limit" => 50
      }

      Authzura.all_input(Note, session, request, instance: MyApp.Authz)
    end
  end

  def create(session, params), do: write(:insert, session, params, fn _scope -> {:ok, %Note{}} end)

  def update(session, id, params) do
    with {:ok, id} <- id(id), do: write(:update, session, params, &target(&1, id))
  end

  defp write(operation, session, params, load) do
    Repo.transaction(fn ->
      with {:ok, scope} <- Authzura.write_scope(Note, session, operation, instance: MyApp.Authz),
           {:ok, note} <- load.(scope),
           {:ok, changeset} <- changeset(note, params, scope),
           {:ok, note} <- Repo.insert_or_update(changeset),
           :ok <- check(scope, note.id),
           {:ok, row} <- Authzura.get(Note, session, note.id, instance: MyApp.Authz) do
        row
      else
        {:error, reason} -> Repo.rollback(reason)
      end
    end)
  end

  # The rows this role may update.
  defp target(scope, id) do
    case Repo.one(from n in scope.target, where: n.id == ^id, lock: "FOR UPDATE") do
      nil -> {:error, :forbidden}
      note -> {:ok, note}
    end
  end

  # The rule must also hold for the row as it was saved.
  defp check(%{check: nil}, _id), do: :ok

  defp check(%{check: check}, id) do
    if Repo.exists?(from n in check, where: n.id == ^id), do: :ok, else: {:error, :forbidden}
  end

  # Only permitted columns from the client, then the values the rule sets itself.
  defp changeset(note, params, scope) do
    case Map.keys(params) -- scope.columns do
      [] ->
        presets = Map.new(scope.presets, fn {column, value} -> {field(column), value} end)

        {:ok,
         note
         |> Ecto.Changeset.cast(params, Enum.map(scope.columns, &field/1))
         |> Ecto.Changeset.change(presets)}

      extra ->
        {:error, {:forbidden_columns, extra}}
    end
  end

  # Columns are database names. Map them here if a schema field has another name.
  defp field(column), do: String.to_existing_atom(column)

  defp id(value) do
    case Ecto.Type.cast(:id, value) do
      {:ok, id} when is_integer(id) -> {:ok, id}
      _nil_or_error -> {:error, {:invalid_input, :id}}
    end
  end

  defp json(nil, default), do: {:ok, default}

  defp json(text, _default) when is_binary(text) do
    with {:error, _reason} <- Jason.decode(text), do: {:error, {:invalid_input, :json}}
  end

  defp json(_other, _default), do: {:error, {:invalid_input, :json}}
end
```

Add your own validations to the changeset. `conn.assigns.authz` is the session that a plug built for this request. Every error goes to one module, `MyAppWeb.AuthzError`. If the app has none, create it from [debugging.md](debugging.md#answer-the-client).

```elixir
def index(conn, %{"project_id" => project_id} = params) do
  case MyApp.Notes.list(conn.assigns.authz, project_id, params) do
    {:ok, notes} -> json(conn, %{data: notes})
    {:error, reason} -> MyAppWeb.AuthzError.respond(conn, reason)
  end
end
```

## Writes

`write_scope/4` runs nothing. It returns `{:ok, %{target:, check:, columns:, presets:}}` or `{:error, reason}`, and your code must apply all four inside one transaction, as above. For a delete, use `scope.target` with the id and `Repo.delete_all`. `check` is `nil` for a delete and `target` is `nil` for an insert. `admin_role` does not bypass it.

## Database functions

```elixir
with :ok <- Authzura.authorize_function(session, {"public", "search_notes"}, instance: MyApp.Authz) do
  MyApp.Notes.search(session, text)
end
```

This answers only whether the role may call the function. If it needs session values as arguments, pass them yourself. If it returns rows of a table with rules, limit them with `filter_rows/3`.

## filter_rows

`filter_rows/3` returns `{:ok, query, permission}` with only the row rule added. It is for code that builds the final SQL itself, such as a query library. That code must then:

- Allow only `permission.columns`, in the output and in every filter and sort it adds.
- Limit rows to the smaller of its own limit and `permission.limit`, for each parent row in a nested read. `nil` means no limit.
- Return a count or another aggregate only if `permission.allow_aggregations` is true. At the root, `permission.root_fields` must also be `:all` or contain `:select_aggregate`.
- Call `filter_rows/3` for each table it joins.

Unions, `or_where` and `exclude(:where)` are as unsafe here as after `scope/3`.

Further reading: <https://hexdocs.pm/authzura/querying.html>
