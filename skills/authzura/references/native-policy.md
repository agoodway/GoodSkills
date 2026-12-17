# System roles in native mode

System roles belong to the application and change only by migration. Customers' own roles are data. See [native-tenants.md](native-tenants.md).

## Add a role

```elixir
defmodule MyApp.Repo.Migrations.AddMemberRole do
  use Ecto.Migration
  use Authzura.Native.Migration

  # Generated once. Never change it: assignments and code refer to it.
  @member_id "8f3b8a52-6c0e-4c61-9d2a-3a5f0b7e1c11"

  @own_org %{"v" => 1, "where" => %{"org_id" => %{"eq" => %{"session" => "org-id"}}}}

  def change do
    transition([
      {{:role, "member"},
       from: :absent, to: %{"id" => @member_id, "description" => "Organization member"}},
      {{:tracked_table, "public.note"}, from: :absent, to: %{}},
      {{:permission, "member", "public.note", :select},
       from: :absent, to: %{"columns" => ["id", "title", "org_id"], "filter" => @own_org}},
      {{:permission, "member", "public.note", :insert},
       from: :absent,
       to: %{
         "columns" => ["title"],
         "check" => @own_org,
         "presets" => %{"v" => 1, "set" => %{"org_id" => %{"session" => "org-id"}}}
       }}
    ])
  end
end
```

- Create your own UUID, once, with `Ecto.UUID.generate()`. Keep it in one place in the app too. `grant` needs it, and the library has no function that finds a role id by name.
- A role name is lower case: letters, digits and `_`, starting with a letter.
- The preset sets `org_id` on the server. The client cannot send it, because it is not in `columns`.
- Track a table once. Later roles for `public.note` leave that step out.

Run it up, down and up again in development. Running nodes load it without a deploy or a reload.

## Change a role

Generate the step, then edit only `to:`. Here the flag takes `role:table:operation`, unlike the Hasura generator.

```bash
mix authzura.gen.native_migration member_reads_body --repo MyApp.Repo \
  --permission member:public.note:select
```

Other flags: `--role name`, `--table s.t`, `--relationship s.t:object:name`, `--drop`. There is no flag for functions. Write `{:tracked_function, "public.search"}` and `{:function_permission, "public.search", "member"}` steps by hand, with `to: %{}`.

| Operation | Must have           | May have                                                         |
| --------- | ------------------- | ---------------------------------------------------------------- |
| `:select` | `columns`, `filter` | `row_limit`, `allow_aggregations`, `root_fields`, `backend_only` |
| `:insert` | `columns`, `check`  | `presets`, `backend_only`                                        |
| `:update` | `columns`, `filter` | `check`, `presets`, `backend_only`                               |
| `:delete` | `filter`            | `backend_only`                                                   |

List every column by name. `"*"` is refused. A missing `columns` is not: it grants no column.

## Filter syntax

A stored filter or check is `{"v": 1, "where": expression}`. A stored preset is `{"v": 1, "set": {column: value}}`. A filter from a request is the bare expression, with no envelope.

| Meaning           | Native                                                                 | Hasura mode                                       |
| ----------------- | ---------------------------------------------------------------------- | ------------------------------------------------- |
| Equal             | `{"title": {"eq": "a"}}`                                               | `{"title": {"_eq": "a"}}`                         |
| Session variable  | `{"org_id": {"eq": {"session": "org-id"}}}`                            | `{"org_id": {"_eq": "X-Hasura-Org-Id"}}`          |
| All of            | `{"and": [a, b]}`                                                      | `{"_and": [a, b]}`, or several keys in one object |
| Any of, not       | `{"or": [a, b]}`, `{"not": a}`                                         | `{"_or": [a, b]}`, `{"_not": a}`                  |
| Other comparisons | `neq`, `gt`, `gte`, `lt`, `lte`                                        | `_neq`, `_gt`, `_gte`, `_lt`, `_lte`              |
| In a list, or not | `in`, `not.in`                                                         | `_in`, `_nin`                                     |
| Is null, or not   | `{"body": {"is": null}}`, `{"body": {"is": "not.null"}}`               | `{"body": {"_is_null": true}}`, or `false`        |
| Text pattern      | `like`, `ilike`, `not.ilike`                                           | `_like`, `_ilike`, `_nilike`                      |
| Row in a table    | `{"exists": {"table": ["public", "membership"], "where": expression}}` | `_exists` with `_table` and `_where`              |
| Every row         | `{"and": []}`                                                          | `{}`                                              |

- In native mode the string `"X-Hasura-Org-Id"` is only text. The rule compares the column with that text, not with the session.
- Each native object has exactly one key. `{"a": ..., "b": ...}` is refused. Use `and`.
- `exists` and relationships work only in system roles.
- The rest of the native operators are in `deps/authzura/lib/authzura/sources/native/filter.ex`.

## Remove a role

Removing a role that is in use refuses with `:has_dependents`, also in a rollback. Nothing is deleted for you. A raw `DELETE` in SQL would remove the assignments without an audit record, so never use it.

1. Give its users another role that allows no more than they have now, and ship code that no longer grants the old one or builds tenant roles on it.
2. List what depends on it. There is no API for this across tenants. Reading the `authzura` tables with SQL is fine. Writing to them is not.

   ```sql
   SELECT r.*, (SELECT jsonb_agg(p) FROM authzura.permissions p WHERE p.role_id = r.id) AS permissions
   FROM authzura.roles r WHERE r.base_role_id = '8f3b8a52-6c0e-4c61-9d2a-3a5f0b7e1c11';

   SELECT * FROM authzura.user_roles
   WHERE role_id = '8f3b8a52-6c0e-4c61-9d2a-3a5f0b7e1c11' OR role_id IN
     (SELECT id FROM authzura.roles WHERE base_role_id = '8f3b8a52-6c0e-4c61-9d2a-3a5f0b7e1c11');
   ```

3. Save both lists. A rollback restores the role and its permissions, not the tenant roles, their permissions or any assignment.
4. Tell the customers whose tenant roles go away. Remove each tenant role with `Authzura.Roles.delete/2`, which also removes its assignments, then each assignment of the role itself, expired ones too, with `Authzura.Assignments.revoke/2`. Both write audit records.
5. Generate and run the migration. `--drop` removes the role's own permissions first.

   ```bash
   mix authzura.gen.native_migration remove_member --repo MyApp.Repo --role member --drop
   ```

Other refusals mean the same as in [hasura-policy.md](hasura-policy.md#refusals).

Further reading: <https://hexdocs.pm/authzura/native.html>
