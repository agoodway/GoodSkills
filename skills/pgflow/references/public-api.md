# Typed operational API

Prefer these repository-explicit APIs over handwritten SQL. They return PgFlow schemas or typed summary structs and keep dashboard/application queries aligned with the database contract.

## Definitions and schedules

```elixir
PgFlow.Definitions.get_flow(MyApp.Repo, "process_order")
PgFlow.Definitions.list_flows(MyApp.Repo, cursor: nil, limit: 50)
PgFlow.Definitions.list_steps(MyApp.Repo, "process_order")
PgFlow.Definitions.list_deps(MyApp.Repo, "process_order")
PgFlow.Definitions.get_job(MyApp.Repo, "send_email")
PgFlow.Definitions.list_jobs(MyApp.Repo)
PgFlow.Definitions.get_cron(MyApp.Repo, "daily_report")
PgFlow.Definitions.list_crons(MyApp.Repo)

# helpers V08+
PgFlow.Definitions.schedule(MyApp.Repo, "daily_report", "0 9 * * *", input: %{})
PgFlow.Definitions.set_cron_active(MyApp.Repo, "daily_report", false)
PgFlow.Definitions.unschedule(MyApp.Repo, "daily_report")
```

`get_*` returns `{:ok, summary}` or `{:error, :not_found}`. Flow/job/cron
summary lists are deterministic and cursor/limit based; `list_steps/2` and
`list_deps/2` return the complete ordered collection. Non-UTC cron `next_run_at`
requires an IANA-compatible `Calendar.TimeZoneDatabase`.

`PgFlow.Definitions.unschedule/2` removes the schedule from every available backend; on `pg_cron` it removes only the current database role's `pgflow:<slug>` entry. From helpers V08 the cron functions take `backend:`, and with `cron_backend: :disabled` the writes return `{:error, :cron_disabled}`. See [cron.md](cron.md). An absent schedule is a no-op; a visible foreign-owned schedule returns `{:error, :not_owned}`.

## Runs and tasks

```elixir
PgFlow.Runs.get(MyApp.Repo, run_id)
PgFlow.Runs.get_with_states(MyApp.Repo, run_id)
PgFlow.Runs.list(MyApp.Repo, flow_slug: "process_order", status: "failed", limit: 50)
PgFlow.Runs.count(MyApp.Repo, flow_type: "flow", time_range: :last_24h)
PgFlow.Runs.list_step_states(MyApp.Repo, run_id)
PgFlow.Runs.list_run_tasks(MyApp.Repo, run_id)
PgFlow.Runs.get_step_task(MyApp.Repo, run_id, "charge", 0)
PgFlow.Runs.history(MyApp.Repo, "process_order", limit: 20)
```

`list/2` and `count/2` take the same filters: `flow_slug`, `status`, and `flow_type` (a value, a list, or `{:not, value_or_list}`), `time_range`, `started_after`/`started_before`, and `input_contains`. `list/2` also takes `cursor` and `limit`.

### Search runs

From 0.10.0, `list/2` and `count/2` also accept text filters. All are case-insensitive and match literal text, and blank values are ignored.

| Option                | Matches                                                                        | Time window                                   |
| --------------------- | ------------------------------------------------------------------------------ | --------------------------------------------- |
| `:search`             | Run ID prefix, flow and step slugs, step and task errors, run input and output | Last 24 hours unless you set one              |
| `:error_contains`     | Step and task errors                                                           | Last 24 hours unless you set one              |
| `:payload_contains`   | Run input and output, step and task outputs                                    | Required, or `{:error, :missing_time_window}` |
| `:run_id_prefix`      | Start of the run UUID                                                          | None                                          |
| `:flow_slug_contains` | Flow slug                                                                      | None                                          |
| `:step_slug_contains` | Step slugs                                                                     | None                                          |

```elixir
PgFlow.Runs.list(MyApp.Repo, error_contains: "connection refused", time_range: :last_7d)
PgFlow.Runs.count(MyApp.Repo, search: "order-42", time_range: :last_24h, timeout: 10_000)
PgFlow.Runs.list(MyApp.Repo, payload_contains: "receipt-42", time_range: :last_hour)
```

- `:payload_contains` needs `:time_range` or `:started_after`; `:started_before` alone is not enough.
- With only `:started_before`, `:search` and `:error_contains` cover the 24 hours before it.
- Payloads are unindexed and matched as PostgreSQL's JSON text, so keep the window small. Quotes, backslashes, and newlines are escaped there: pass `~S(say \"hi\")` to find `say "hi"`.
- `:timeout` sets the query timeout in milliseconds and `:offset` skips matching runs.

Each `PgFlow.RunSummary` has an `error_message` with the run's primary error, or `nil`. It leaves out errors from retries that later succeeded, while `:search` and `:error_contains` still match them, so a match can have no `error_message`.

Operational actions are route-aware:

- `PgFlow.Runs.count_queue_messages/4` counts live/archive messages by persisted `(queue_name, message_id)`.
- `PgFlow.Runs.make_available/2` resets queued task visibility for a run.
- `PgFlow.Runs.delete/2` calls `pgflow.delete_run(uuid)` (helpers V07) to remove a run's lifecycle rows and its exact live/archived messages. An absent run is a no-op; an invalid persisted flow slug returns `{:error, :invalid_flow_slug}`. It does not interrupt a running handler. PgFlow has no per-run cancel or fail API; see [operations.md](operations.md).

## Workers and metrics

```elixir
PgFlow.Workers.healthy?(MyApp.Repo, "process_order")
PgFlow.Workers.get(MyApp.Repo, worker_id)
PgFlow.Workers.list(MyApp.Repo, flow_slug: "process_order", health_status: :healthy)
PgFlow.Workers.list_tasks(MyApp.Repo, worker_id)
PgFlow.Metrics.overview(MyApp.Repo)
```

Worker health is heartbeat-derived: healthy under 30 seconds, stale through 60 seconds, then dead; stopped/deprecated workers are dead. `PgFlow.Workers.delete/2` deletes only the worker row and clears task attribution via the foreign key; it does not stop a live worker. Use `PgFlow.stop_worker/1` for an operator stop.

## Local worker controls

These act on worker processes on the current node, not on persisted rows:

```elixir
{:ok, pid} = PgFlow.start_worker(MyApp.Flows.Import, max_concurrency: 4)
{:ok, status} = PgFlow.scale_worker(MyApp.Flows.Import, batch_size: 2, timeout: 5_000)
status_or_nil = PgFlow.check_worker(MyApp.Flows.Import)
:ok = PgFlow.stop_worker(MyApp.Flows.Import)
```

Return values, errors, and timeout behavior are in [operations.md](operations.md).

Use raw SQL only for objects not exposed here (migration preflight, exact function signatures, pgmq internals). Validate identifiers and summarize results rather than exposing raw rows.

## SQL progress read model

`pgflow.step_progress` exposes one row per `(run_id, step_slug)` for host SQL
consumers such as GraphQL subscriptions. Its columns are `run_id`, `flow_slug`,
`run_status`, `run_input`, `run_started_at`, `run_completed_at`, `run_failed_at`,
`step_slug`, `step_status`, `skip_reason`, `step_output`, `step_started_at`,
`step_completed_at`, `step_failed_at`, and `step_skipped_at`.

The view includes complete run input and step output. Expose only authorized
fields through an application view. For Elixir callers, continue using
`PgFlow.Runs` and `PgFlow.Context` rather than querying pgflow tables.
