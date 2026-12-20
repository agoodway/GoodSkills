# Close a permission leak in production

Contain first, then fix the rule. No step here needs a deploy of the application.

**Do not `UPDATE` the stored rules by hand**, even when someone senior asks for it. Nothing checks the new value: a typing mistake opens the table wider or blocks every role. The next migration then refuses, because the stored value is not the one it expects. The migration below changes the same row in about the same time, and it can be rolled back.

Do not put back an older copy of the stored row either. It brings back every older rule, for every role.

## 1. Contain

Take the fastest of these that stops the leak:

- Turn off the route or feature, if a switch exists.
- Stop issuing sessions with the role, if your login code can do that without a deploy.
- Native mode, one user or one tenant role: `Authzura.Assignments.revoke/2`, or `Authzura.Roles.delete/2`. Sessions built after that are refused. One already built, as in an open LiveView, keeps an assignment until it is built again. With `assignments: :claims`, `revoke/2` changes nothing: stop issuing the claim.
- Remove the role's permission with step 2. The role then gets `:forbidden`, which is safer than other customers' rows. This does not stop a role set as `admin_role`: no rule limits it.

## 2. Change the rule without a deploy

A rule change is only a database write. Running nodes load it within `poll_interval`, 5 seconds by default.

**Hasura mode without `metadata: :migrations`:** fix the permission where you always change it, in Hasura or in the metadata directory. Fix the directory too, or the next apply brings the fault back.

**While the app [moves to native mode](hasura-to-native.md):** the instance's `source:` decides which rules leak. Fix that side first. Before the switch, then fix the native side too, or the switch brings the leak back. While old and new nodes run side by side, both sides are in force: fix both at once.

**Native mode, or migrations own the metadata:**

1. Check out the commit that production runs. Point the repo at production with the deploy login. Generating only reads.
2. Generate the step from what is stored.

   ```bash
   # Native mode: role:table:operation
   mix authzura.gen.native_migration fix_editor_note --repo MyApp.Repo \
     --permission editor:public.note:select

   # Hasura mode: table:operation:role
   mix authzura.gen.metadata_migration fix_editor_note --repo MyApp.Repo \
     --permission public.note:select:editor
   ```

   Edit only `to:`. If the right rule is not certain yet, add `--drop`. It writes `to: :absent`, which denies the role.
3. Run it on a restored copy, or on a development database with the same rule. Read as the role with two organizations.
4. Get the owner's approval for this one migration.
5. List what is pending, then run up to this version.

   ```bash
   MIX_ENV=prod mix ecto.migrations
   MIX_ENV=prod mix ecto.migrate --to 20260102030405
   ```

   Use the production environment. The development one may hold settings that write rules, such as `create_metadata: true`.

   `--to` also runs every older pending migration. If one is listed, stop and decide about it first.
6. Put the same file, with the same version, in the main branch now. The pipeline finds it recorded and skips it.

Then call `Authzura.reload(MyApp.Authz)` on every node. It must return `:ok`. A node that cannot load the new rules keeps the leaking ones until `max_staleness` passes.

## 3. Verify

- `Authzura.status(MyApp.Authz)` on each node: `fresh?` is true and `last_error` is nil.
- In production, read as the role with new sessions of two organizations. Each must see only its own rows.
- Only then turn the route back on.

## 4. Afterwards

- Find out when the rule was introduced, and use the access logs to see who read what. Tell the person responsible for privacy or security.
- Add a test with two organizations for this role. See [testing.md](testing.md).

Rolling this migration back also brings the leak back.
