# Local Infrastructure (`infra/`)

Shared Podman Compose setup for running **PostgreSQL** (`postgres:17-alpine`) and **NATS JetStream** (`nats:2-scratch`), plus microservices as their sibling repositories are added.

## Quickstart

```bash
cd infra
cp .env.example .env   # optional — compose.yml has local defaults
podman-compose up -d
```

Verify health:

```bash
# Postgres
podman-compose exec postgres pg_isready -U forge_admin -d rivendell_forge

# NATS JetStream monitoring endpoint
curl -s http://localhost:8222/healthz
curl -s http://localhost:8222/jsz
```

Reset data volumes (re-runs Postgres init scripts; `podman-compose down -v` may keep named volumes):

```bash
podman-compose down
podman volume rm rivendell-forge_postgres_data rivendell-forge_nats_data
podman-compose up -d
```

## Local Service Connection Strings

- **Identity (Go, `identity` schema):**
  `postgres://identity_user:identity_dev_pass@localhost:5432/rivendell_forge?sslmode=disable`
- **Smiths (Rust, `smiths` schema):**
  `postgres://smiths_user:smiths_dev_pass@localhost:5432/rivendell_forge?sslmode=disable`
- **NATS JetStream:**
  `nats://localhost:4222`

> **Note:** `compose.yml` uses `:ro,Z` on the Postgres init bind mount for rootless Podman + SELinux compatibility on Linux.
