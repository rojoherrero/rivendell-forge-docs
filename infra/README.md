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

## Local Log Files (`infra/logs/`)

Application services (`identity`, `smiths`) support an optional `LOG_DIR` env var (`/var/log/forge` in `compose.yml`, bind-mounted from `infra/logs/` with `:z` + `keep-id:uid=65532,gid=65532` for rootless Podman `nonroot` compatibility). They tee pure structured JSON lines to both `stdout` (so `podman-compose logs` still works) and daily UTC-rolled files:

- `infra/logs/identity-YYYY-MM-DD.log` *(pure JSONL, rolls automatically at UTC midnight)*
- `infra/logs/smiths-YYYY-MM-DD.log` *(pure JSONL, rolls automatically at UTC midnight)*

Infrastructure containers (`postgres`, `nats`) use Podman's `k8s-file` log driver (`max-size: 10mb`):

- `infra/logs/postgres.log`
- `infra/logs/nats.log`

Useful commands:

```bash
# Follow today's service logs directly with jq
tail -f infra/logs/identity-$(date -u +%F).log | jq .
tail -f infra/logs/smiths-$(date -u +%F).log | jq .

# Rebuild and recreate services to enable LOG_DIR daily rolling
cd infra && podman-compose up -d --build --force-recreate
```

> **Note:** `compose.yml` uses `:ro,Z` on the Postgres init bind mount and `:z` (shared) on `infra/logs` for rootless Podman + SELinux compatibility on Linux.
