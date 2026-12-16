# PgFlow Dashboard

Optional Phoenix LiveView dashboard for monitoring flows, jobs, runs, and workers.

## Installation

### 1. Verify the core schema

```bash
mix pgflow.check_schema --repo MyApp.Repo
```

The core-backed LiveView dashboard needs no separate dashboard schema. Historical
external SQL consumers may install `PgFlowDashboard.Migration`; do not generate
it by default.

### 2. Optional: Add Performance Indexes

For high-traffic dashboards, see [Performance indexes](#performance-indexes).

### 3. Add to Router

```elixir
# lib/my_app_web/router.ex
import PgFlowDashboard.Router

scope "/" do
  pipe_through [:browser]
  pgflow_dashboard "/pgflow", repo: MyApp.Repo, pubsub: MyApp.PubSub
end
```

## Dashboard Pages

| Page           | Content                                                                                                                                           |
| -------------- | ------------------------------------------------------------------------------------------------------------------------------------------------- |
| **Overview**   | Active workers, run counts, key metrics                                                                                                           |
| **Flows**      | Flow definitions with 24h statistics                                                                                                              |
| **Jobs**       | Job definitions with statistics                                                                                                                   |
| **Crons**      | Scheduled tasks with next run times                                                                                                               |
| **Runs**       | Searchable, filterable list with status, duration, error previews, and progress (skipped steps count toward progress)                             |
| **Workers**    | Worker health status and throughput                                                                                                               |
| **Run Detail** | Interactive SVG DAG visualization, Gantt timeline, input/output inspection; skipped steps render distinctly (dashed/ghost) with their skip_reason |

## Run search

From 0.10.0 the Runs page has a search box. It matches run IDs and prefixes, flow and step slugs, step and task errors, and run input and output. Step and task outputs are not included; use `payload_contains` from [public-api.md](public-api.md#search-runs).

- The **Started** filter defaults to Today. Change it to search older runs. With only an end date, search covers the 24 hours before it.
- Live updates pause during a search. Press Enter to refresh, or clear the search to resume.
- If a search times out, narrow the date range. `:query_timeout` (default 10 seconds) applies to the count and to the page of results separately.
- Search terms are in the page URL, so they reach browser history and access logs. Add `"search"` to `config :phoenix, :filter_parameters` to keep them out of Phoenix's logs.

## Performance indexes

```bash
mix pgflow_dashboard.gen.indexes
mix ecto.migrate
```

From 0.10.0 the indexes are versioned by `PgFlowDashboard.IndexMigration`, separately from core and helpers. Workers never need them.

| Version | Adds                                                                                            |
| ------- | ----------------------------------------------------------------------------------------------- |
| V01     | Run status, start, and completion indexes; step status index                                    |
| V02     | Active task error index and a trigram index on step errors; installs `pg_trgm` if it is missing |

- Run the same command to upgrade. It reads earlier migrations to set the rollback version, and counts the unversioned migration from 0.9.0 and older as V01. It raises when the newest version already has a migration.
- Check the printed rollback version. If it says V0 but the database already has these indexes, for example from a squashed migration, change `down(version: 0)` to `down(version: 1)`; otherwise a rollback drops them.
- Keep the generated `@disable_ddl_transaction` and `@disable_migration_lock`, keep it apart from `mix pgflow.setup` migrations, and run only one migrator at a time.
- If a build is interrupted, run the migration again. It replaces the invalid index PostgreSQL leaves behind.
- If the migration role cannot install extensions, have a database administrator install `pg_trgm` first, in a schema on that role's search path.
- Task errors have no trigram index on purpose: it would slow down every retry of a failing task. Do not add one to speed up search without measuring retries.

## Access Control

Protect the dashboard in production:

```elixir
scope "/" do
  pipe_through [:browser, :require_admin]
  pgflow_dashboard "/pgflow", repo: MyApp.Repo, pubsub: MyApp.PubSub
end
```
