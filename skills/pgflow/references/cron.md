# Recurring schedules

Recurring flows and jobs run on one of two backends: PostgreSQL's `pg_cron`, or a supervised Elixir scheduler that PgFlow starts when `pg_cron` is unavailable.

The Elixir backend needs helpers V08. Check `PgFlow.compatibility_report/0`: when `bundled_helpers_version` is 7 (0.7.0 to 0.7.2), schedules need `pg_cron` and the rest of this page does not apply. To move from V07, see [upgrading.md](upgrading.md#from-helpers-v07-to-v08).

## Choose a backend

| `cron_backend`    | Behavior                                                                                                  |
| ----------------- | --------------------------------------------------------------------------------------------------------- |
| `:auto` (default) | `pg_cron` when it is installed in this database and the role has `USAGE` on schema `cron`; else Elixir     |
| `:pg_cron`        | Always `pg_cron`; no Elixir scheduler process                                                             |
| `:elixir`         | Always the Elixir scheduler                                                                               |
| `:disabled`       | No scheduler process and no schedule writes from this app; existing `pg_cron` jobs keep running           |

Set it in the PgFlow supervisor options ([config.md](config.md)). Migrations do not read that config: when the app forces a backend, generate with the matching `--cron-backend elixir` or `--cron-backend pg_cron`.

A role without `USAGE` on schema `cron` gets Elixir under `:auto` even when `pg_cron` is installed, so migrate, deploy, and run operator commands with roles that resolve to the same backend, or force one.

The Elixir backend needs at least one running PgFlow supervisor. Several nodes are safe: row locks let one node start each occurrence. Step handlers must still be idempotent.

## Register a schedule

Declaring `cron:` on a module does not schedule it, and neither does starting a worker. Register it once, with a migration or the API.

```elixir
# cron: accepts only :schedule and :input
@job queue: :daily_report,
     cron: [schedule: "0 9 * * *", input: %{"type" => "daily"}]
```

```bash
mix pgflow.gen.job_migration MyApp.Jobs.DailyReport --cron-timezone America/New_York
mix ecto.migrate
```

```elixir
# Compiled flow or job; also updates an existing schedule
PgFlow.Definitions.schedule(MyApp.Repo, "daily_report", "0 9 * * *",
  input: %{"type" => "daily"},
  timezone: "America/New_York"
)
#=> {:ok, :elixir} or {:ok, :pg_cron}
```

Register, pause, and remove with the same database role.

## Time zones

| Backend   | Zone used                                                                                                                                       |
| --------- | ----------------------------------------------------------------------------------------------------------------------------------------------- |
| Elixir    | Stored per schedule: `--cron-timezone` (generator), `timezone:` (`schedule/4`), else `Etc/UTC`                                                    |
| `pg_cron` | The server's `cron.timezone` for every job. `--cron-timezone` and `timezone:` are ignored; SQL raises a warning when it can see they differ         |

- The supervisor's `cron_timezone:` is only the default for `schedule/4`. Generated migrations do not use it.
- A non-UTC zone on the Elixir backend needs a time zone database, for example `{:tz, "~> 0.28"}` and `config :elixir, :time_zone_database, Tz.TimeZoneDatabase`. Without one, `schedule/4` returns `{:error, :utc_only_time_zone_database}`.
- For a local-time schedule on `pg_cron`, set `cron.timezone` on the server, or force the Elixir backend.
- When clocks change, a fixed-time Elixir schedule still runs once that day.

## Expressions

Use five fields or `@hourly`, `@daily`, `@weekly`, `@monthly`, `@yearly`. When day-of-month and weekday are both restricted, a match on either one runs the schedule. The Elixir backend does not run `@reboot`, `$`, or `pg_cron`'s `N seconds`.

## Pause, resume, remove

```elixir
PgFlow.Definitions.set_cron_active(MyApp.Repo, "daily_report", false)  # pause
PgFlow.Definitions.set_cron_active(MyApp.Repo, "daily_report", true)   # resume
PgFlow.Definitions.unschedule(MyApp.Repo, "daily_report")              # remove from both backends
```

| Situation                           | Result                                                                                     |
| ----------------------------------- | ------------------------------------------------------------------------------------------ |
| Missed while paused (Elixir)        | Skipped; resuming waits for the next occurrence                                            |
| Missed while every node was down    | Elixir runs an overdue, unpaused schedule once, then continues normally                    |
| Migration re-registers a paused one | Stays paused                                                                               |
| `schedule/4` on a paused one        | Resumes it, unless `active: false` is passed                                               |
| `PgFlow.delete_flow/1`              | Leaves the schedule in place; call `unschedule/2` first                                    |

## Privileges

A role that does not own the `pgflow` schema also needs:

```sql
GRANT SELECT, INSERT, UPDATE, DELETE ON pgflow.cron_schedules TO my_app;  -- Elixir backend
GRANT USAGE ON SCHEMA cron TO my_app;                                     -- pg_cron
-- pg_cron pause and resume call cron.alter_job, which ordinary roles cannot execute by default:
-- grant EXECUTE on the cron.alter_job signature that \df cron.alter_job shows
```

## Schedules stopped after a backend change

Switching backends does not move schedules. With `:auto`, installing `pg_cron` selects it at the next boot, and schedules stored for Elixir stop.

1. **Confirm.** The scheduler logs `pg_cron is now available, so these Elixir schedules no longer run: ...`. `mix pgflow.check_schema` reports the same slugs, and any slug active on both backends, which can run twice.
2. **Inventory.** `SELECT flow_slug, cron_expression, input, timezone, active FROM pgflow.cron_schedules;`
3. **Fix.** Either set `cron_backend: :elixir` and restart to keep them where they are, or move each one: `unschedule/2`, then `schedule/4` with its saved input and `active` value. Before moving, check that `SHOW cron.timezone;` (as a superuser or `pg_read_all_settings` member) matches the saved zone.

## Migrations that call `cron.schedule`

Schedule migrations generated before helpers V08 call `cron.schedule` directly. Databases that already ran them need no change. Replayed where `pg_cron` is missing, they fail with `schema "cron" does not exist`. To make the history replay there:

1. Guard the old statement so it is skipped without `pg_cron`:

   ```sql
   DO $$ BEGIN
     IF to_regnamespace('cron') IS NOT NULL THEN
       PERFORM cron.schedule(/* original arguments */);
     END IF;
   END $$;
   ```

2. Add a migration after the V08 wrapper that registers the schedule on whichever backend exists: `SELECT pgflow.schedule_cron('daily_report', '0 9 * * *', '{"type":"daily"}'::jsonb);`

Do not replace the old call with `pgflow.schedule_cron` in place: it runs before the V08 wrapper, so the function does not exist yet. For the same reason, migrations that call `PgFlow.FlowCompiler.compile/1` at run time must sort after the V08 wrapper or pass `cron_backend: :pg_cron`.
