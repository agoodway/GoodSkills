---
name: bootstrap-phoenix-docker
description: Bootstrap Docker releases for Phoenix applications. Use when the user wants to containerize a Phoenix app, add Docker support, create a production Dockerfile, set up release configuration, or deploy Phoenix with Docker. Triggers on "docker", "containerize", "release", "deploy phoenix", "production build", or when setting up CI/CD pipelines for Phoenix.
---

# Phoenix Docker Release Bootstrap

Generate production-ready Docker releases for Phoenix applications.

## Prerequisites

- Existing Phoenix application with Ecto (database)
- Mix installed locally

## Workflow

### 1. Generate Release Files

Run in project root:

```bash
mix phx.gen.release --docker
```

This generates:
- `lib/<app>/release.ex` - Migration and seeding helpers
- `rel/overlays/bin/server` - Server start script
- `rel/overlays/bin/migrate` - Migration runner
- `Dockerfile` - Multi-stage production build
- `.dockerignore` - Build exclusions

### 2. Configure Runtime Environment

Edit `config/runtime.exs` to read from environment variables:

```elixir
import Config

if config_env() == :prod do
  database_url =
    System.get_env("DATABASE_URL") ||
      raise "DATABASE_URL not set"

  config :my_app, MyApp.Repo,
    url: database_url,
    pool_size: String.to_integer(System.get_env("POOL_SIZE") || "10")

  secret_key_base =
    System.get_env("SECRET_KEY_BASE") ||
      raise "SECRET_KEY_BASE not set"

  host = System.get_env("PHX_HOST") || "example.com"
  port = String.to_integer(System.get_env("PORT") || "4000")

  config :my_app, MyAppWeb.Endpoint,
    url: [host: host, port: 443, scheme: "https"],
    http: [ip: {0, 0, 0, 0}, port: port],
    secret_key_base: secret_key_base
end
```

### 3. Record the Deployed Commit

Bake the git commit SHA into the image as `/app/REVISION`, so the running app can report which commit is deployed. `bootstrap-openapi` serves it at `GET /api/v1/version`. Builds without the build arg get `unknown`.

Edit the generated `Dockerfile`:

1. Add the global default next to the other top-level `ARG`s:

   ```dockerfile
   ARG GIT_SHA=unknown
   ```

2. In the builder stage, redeclare it right after `RUN mix release` and write the file. Every `RUN` after an `ARG` rebuilds when its value changes, so declaring it here keeps the deps and compile layers cached across commits:

   ```dockerfile
   RUN mix release

   ARG GIT_SHA
   RUN echo -n "${GIT_SHA}" > /app/REVISION
   ```

3. In the final stage, copy it in after the release:

   ```dockerfile
   COPY --from=builder --chown=nobody:root /app/_build/${MIX_ENV}/rel/my_app ./
   COPY --from=builder --chown=nobody:root /app/REVISION /app/REVISION
   ```

The paths assume the generated layout (`WORKDIR /app` in both stages). If the builder uses another `WORKDIR` (a monorepo, say `/workspace/app`), write and copy from that directory. The runtime path stays `/app/REVISION`.

Then make the deploy pass the SHA. Add or update the `deploy` recipe in the project's `justfile`:

```just
# Deploy to Fly.io with the current commit recorded in the image
deploy:
    #!/usr/bin/env bash
    set -euo pipefail
    GIT_SHA="$(git rev-parse HEAD)"
    fly deploy --build-arg "GIT_SHA=${GIT_SHA}"
```

Keep any flags an existing recipe already passes (`--config`, `--dockerfile`, `--build-secret`) and append `--build-arg`. With no `justfile` and no Fly, the `docker build` command in step 4 passes the same build arg.

### 4. Build Docker Image

```bash
docker build --build-arg "GIT_SHA=$(git rev-parse HEAD)" -t my_app:latest .
```

### 5. Run Container

```bash
# Generate a secret
mix phx.gen.secret

# Run with environment variables
docker run -d \
  -p 4000:4000 \
  -e DATABASE_URL="ecto://user:pass@host/db" \
  -e SECRET_KEY_BASE="generated_secret_here" \
  -e PHX_HOST="localhost" \
  my_app:latest
```

### 6. Run Migrations

Before starting the app or as part of deployment:

```bash
docker run --rm \
  -e DATABASE_URL="ecto://user:pass@host/db" \
  my_app:latest /app/bin/migrate
```

Or from within the container:

```bash
/app/bin/my_app eval "MyApp.Release.migrate"
```

## Common Customizations

### Add Health Check Endpoint

Add to router for container orchestration:

```elixir
get "/health", HealthController, :index
```

Simple controller:

```elixir
defmodule MyAppWeb.HealthController do
  use MyAppWeb, :controller

  def index(conn, _params) do
    json(conn, %{status: "ok"})
  end
end
```

### Configure DNS Clustering

For multi-node deployments, edit `rel/env.sh.eex`:

```bash
export RELEASE_DISTRIBUTION=name
export RELEASE_NODE=<%= @release.name %>@${HOSTNAME}
```

And configure in `runtime.exs`:

```elixir
if dns_query = System.get_env("DNS_CLUSTER_QUERY") do
  config :my_app, :dns_cluster_query, dns_query
end
```

### Custom Release Commands

Add to `lib/<app>/release.ex`:

```elixir
def seed do
  load_app()
  for repo <- repos() do
    {:ok, _, _} = Ecto.Migrator.with_repo(repo, fn repo ->
      Code.eval_file(Path.join([:code.priv_dir(:my_app), "repo", "seeds.exs"]))
    end)
  end
end
```

## Environment Variables Reference

| Variable | Required | Description |
|----------|----------|-------------|
| `DATABASE_URL` | Yes | PostgreSQL connection string |
| `SECRET_KEY_BASE` | Yes | 64+ char secret (use `mix phx.gen.secret`) |
| `PHX_HOST` | No | Production hostname |
| `PORT` | No | HTTP port (default: 4000) |
| `POOL_SIZE` | No | DB pool size (default: 10) |
| `DNS_CLUSTER_QUERY` | No | DNS query for clustering |

## Reference Files

- **Dockerfile Template**: See `references/dockerfile.md` for customizing the Dockerfile
