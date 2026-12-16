# Debug PgFlow

Inspect persisted state without mutating it. Prefer `PgFlow.Runs`, `PgFlow.Workers`, `PgFlow.Definitions`, and `PgFlow.Metrics` over handwritten SQL; see [public-api.md](public-api.md).

## Resolve the target

- `/pgflow debug <uuid>`: one run.
- `/pgflow debug :process_order`: recent runs for a flow.
- `/pgflow debug failed`: recent failures.
- Without a target, ask which of those the user means.

## Read state

Run and all step states:

```elixir
{:ok, run} = PgFlow.Runs.get_with_states(MyApp.Repo, run_id)
{:ok, tasks} = PgFlow.Runs.list_run_tasks(MyApp.Repo, run_id)
```

Recent flow runs or failures:

```elixir
{:ok, runs} = PgFlow.Runs.list(MyApp.Repo,
  flow_slug: "process_order",
  limit: 20
)

{:ok, failures} = PgFlow.Runs.list(MyApp.Repo,
  status: "failed",
  limit: 20
)
```

Runs by error text or any known detail (0.10.0 and later; both default to the last 24 hours):

```elixir
{:ok, runs} = PgFlow.Runs.list(MyApp.Repo, error_contains: "timeout", time_range: :last_7d)
{:ok, runs} = PgFlow.Runs.list(MyApp.Repo, search: "order-42", time_range: :last_24h)
Enum.map(runs, &{&1.run_id, &1.status, &1.error_message})
```

See [public-api.md](public-api.md#search-runs) for the other text filters and their time windows.

Worker and queue health:

```elixir
{:ok, healthy?} = PgFlow.Workers.healthy?(MyApp.Repo, "process_order")
{:ok, workers} = PgFlow.Workers.list(MyApp.Repo, flow_slug: "process_order")
{:ok, queued} = PgFlow.Runs.count_queue_messages(
  MyApp.Repo,
  "process_order",
  run_id,
  location: :all
)
```

Use `PgFlow.check_worker(Module)` for the local worker's lifecycle, active task count, and effective versus configured limits (`nil` when none runs on this node). Use `PgFlow.FlowStarter.module_status(Module)` to distinguish pending/retrying, succeeded, and permanently failed startup. `ready?/0` means every module reached a terminal state; it can be true when modules failed. Run `mix pgflow.check_schema --repo MyApp.Repo` for schema/signature failures; in `:notify` mode its warnings flag immediate triggers and missing throttle rows, which leave workers waiting for the fallback poll.

## Interpret state

- `condition_unmet`, `dependency_skipped`, and `handler_failed` are expected skip reasons; a run with skipped steps can complete.
- A non-cascade skipped dependency is absent from a dependent handler's input map, not present as `nil`.
- `attempts_count` is aggregated per task row. Use structured logs/telemetry keyed by run, step, and task index for an attempt-by-attempt timeline.
- A started task beyond its effective timeout plus stale threshold is eligible for recovery. `permanently_stalled_at` means the recovery requeue cap was exceeded; it does not itself terminalize the run.
- Message ownership is `(queue_name, message_id)`, never message ID alone.
- A recurring flow with no new runs: compare `PgFlow.Definitions.list_crons/2` for `backend: :elixir` and `backend: :pg_cron`, then follow [cron.md](cron.md#schedules-stopped-after-a-backend-change).
- Tasks that start only every 30 seconds or so in `:notify` mode mean LISTEN is not delivering. Run `mix pgflow.check_schema` for trigger and throttle problems; if it is clean and `repo` uses a pooler, see [config.md](config.md#listen-behind-a-pooler).
- A growing queue with no healthy persisted worker usually points to bootstrap failure, a stopped worker, stale heartbeat, or database connectivity, not merely an empty local process registry.

## Report

Summarize run status/timing, step states, task attempt/requeue data, worker health, queue count, last errors, and the evidence-based diagnosis. Do not invent individual attempt history from the aggregate task row.

Keep this command read-only. If mutation is requested, name the exact public operation and its consequences: `Runs.make_available/2`, `Runs.delete/2`, `Definitions.unschedule/2`, `PgFlow.scale_worker/2`, or `PgFlow.stop_worker/1`. There is no per-run cancel or fail API: `Runs.delete/2` discards history and does not stop a running handler. Never delete a persisted worker row as a substitute for stopping its live process.
