# Managed retirement and erasure

`Tango.Erasure` (0.5.0+, schema V05) retires grants, invalidates attempts, deletes their credential rows and verifies the deletion. It runs inside host `Ecto.Multi` transactions on Tango's configured Repo and makes no network calls. Confirm the module exists in the resolved source and that the marker reads `Tango version=5` before writing calls. The full contract lives in the resolved `deps/tango/docs/erasure.md`.

Erasure works in either lifecycle mode. Hosts that own the credential lifecycle set `config :tango, managed: true` on every node. In managed mode, direct `create_session/3` and `exchange_code/4`, single, tenant and provider revoke, provider deletion, deactivation and slug changes, and the three cleaners return `{:error, :managed_only}`. Finalization also stops copying a predecessor refresh token. Use staged flows plus the operations below.

## Terms

- **Grant**: a `tango_connections` row, identified by `id` plus `grant_uuid`.
- **Attempt**: a `tango_oauth_sessions` row, identified by `id` plus `attempt_uuid`, with at most one candidate in `tango_authorizations`.
- **Target**: one inventory map, passed unchanged. It carries `prefix`, `kind`, `id`, the UUID, `tenant_id`, `provider_id`, `provider_slug` and, for attempts, `completion_mode` and `candidate_id` (an explicit `nil` included).

## Inventory

```elixir
{:ok, rows} = Tango.Erasure.inventory(Repo, kind: :grant, after_id: 0, limit: 500)
{:ok, rows} = Tango.Erasure.inventory(Repo, kind: :attempt, after_id: last_id, limit: 500)
```

Page by the last returned `id` until the result is empty, and rescan to catch concurrent commits. Inventory spans all tenants and contains routing metadata, never tokens, so keep it server-side. Select a target by a trusted host binding such as a recorded `grant_uuid`, never by browser input.

## Operations

Each step runs inside a host Multi. Take `tenant` from server authority, not from the target.

```elixir
alias Tango.Erasure

# Stop future active lookups. A repeat returns :already_retired.
Ecto.Multi.new()
|> Erasure.multi_retire(:retired, tenant, grant_target)
|> Repo.transaction()

# Close an attempt to claim, staging, verification, finalize and consume.
Ecto.Multi.new()
|> Erasure.multi_invalidate(:closed, tenant, attempt_target)
|> Repo.transaction()

# Delete, optionally behind a host fence step.
Ecto.Multi.new()
|> Erasure.multi_lock(:locked, tenant, target)
# host claim / lease check here
|> Erasure.multi_erase(:deleted, tenant, target)
# host evidence here
|> Repo.transaction()

# After commit, outside any transaction:
:ok = Erasure.verify_absent(Repo, tenant, target)
```

Order of work:

1. A grant must be retired (`:revoked`) before erasure. Active and expired grants need an explicit `multi_retire/4`.
2. Grant erasure refuses while any session or candidate references the grant (`expected_connection_id`, candidate `expected_connection_id` or `verified_connection_id`). Erase each referencing attempt first, in its own transaction.
3. An unexpired attempt must be invalidated before erasure. Erasing an attempt also deletes its matched candidate.
4. Use one erase target per transaction. When a host transaction touches several routes, call `Erasure.lock_generations(Repo, [{provider_id, tenant_id}, ...])` once, first, with every pair.
5. Successful erasure returns `%{id:, grants:, sessions:, candidates:}`, writes a bounded audit event and seals a binding digest in `tango_issuances`. A matching repeat returns `:already_absent`; never count that as a fresh deletion.
6. After an ambiguous commit, call `verify_absent/3` before retrying.

## Errors

| Result | Meaning |
| --- | --- |
| `:mismatch` | Target does not match a live row for this tenant, provider, slug and UUID, or the candidate set changed since inventory. Rescan and retry. |
| `:ineligible` | Wrong state for the action: erase on an active/expired grant (retire first) or on an open, unexpired attempt (invalidate first). |
| `:dependent_attempts` | The grant is still referenced. Erase the referencing attempts first. |
| `:unproven` | No matching sealed binding: the row vanished without Tango erasure, or the target belongs to another tenant. Investigate; do not report it as erased. |
| `:occupied` | A row with the target's UUID, numeric ID or references still exists. |
| `:transaction_open` | `verify_absent/3` was called inside a transaction. Call it after commit. |
| `:wrong_store` | Repo is not Tango's configured Repo, or a dynamic repo or prefix differs. |
| `:invalid_lock` / `:invalid_page` | Bad `lock_generations/2` pairs or call outside a transaction / bad inventory options. |
| `:storage_failure` | Database error; the Multi rolled back. |

## Limits

Erasure deletes live rows on the configured database only. It does not reach backups, WAL, replicas or old snapshots. It does not revoke provider-side consent or recall tokens already handed out. The registry permanently reserves numeric IDs and UUIDs, grows with every issuance, and blocks V05 rollback once it holds any row. Prior audit rows survive with the connection FK set to NULL.
