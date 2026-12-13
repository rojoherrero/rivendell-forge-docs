# Local Infrastructure (`infra/`)

Shared Podman Compose setup for running **PostgreSQL** (`postgres:17-alpine`), **NATS JetStream** (`nats:2-scratch`), the microservices (`identity`, `smiths`, `materials`), **Forge Web UI** (`web`), and the single-origin **Caddy Gateway** (`http://localhost:8080`).

## Quickstart

```bash
cd infra
cp .env.example .env   # optional — compose.yml has local defaults
podman-compose up -d --build
# Open http://localhost:8080 (seeded steward: elrond@rivendell.elf / mithril-steward-secret)
```

Verify health through the Gateway:

```bash
# Service readiness probes via Caddy Gateway
curl -s http://localhost:8080/health/identity
curl -s http://localhost:8080/health/smiths
curl -s http://localhost:8080/health/materials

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
- **Materials (Swift, `materials` schema — REST `:8083`, internal gRPC `:9093`):**
  `postgres://materials_user:materials_dev_pass@localhost:5432/rivendell_forge?sslmode=disable`
- **NATS JetStream:**
  `nats://localhost:4222`

## Local Log Files (`infra/logs/`)

Application services (`identity`, `smiths`, `materials`) support an optional `LOG_DIR` env var (`/var/log/forge` in `compose.yml`, bind-mounted from `infra/logs/` with `:z` + `keep-id:uid=65532,gid=65532` for rootless Podman `nonroot` compatibility). They tee pure structured JSON lines to both `stdout` (so `podman-compose logs` still works) and daily UTC-rolled files:

- `infra/logs/identity-YYYY-MM-DD.log` *(pure JSONL, rolls automatically at UTC midnight)*
- `infra/logs/smiths-YYYY-MM-DD.log` *(pure JSONL, rolls automatically at UTC midnight)*
- `infra/logs/materials-YYYY-MM-DD.log` *(pure JSONL, rolls automatically at UTC midnight)*

Infrastructure containers (`postgres`, `nats`, `web`, `gateway`) use Podman's `k8s-file` log driver (`max-size: 10mb`):

- `infra/logs/postgres.log`
- `infra/logs/nats.log`
- `infra/logs/web.log`
- `infra/logs/gateway.log`

Useful commands:

```bash
# Follow today's service logs directly with jq
tail -f infra/logs/identity-$(date -u +%F).log | jq .
tail -f infra/logs/smiths-$(date -u +%F).log | jq .
tail -f infra/logs/materials-$(date -u +%F).log | jq .

# Rebuild and recreate services to enable LOG_DIR daily rolling
cd infra && podman-compose up -d --build --force-recreate
```

> **Note:** `compose.yml` uses `:ro,Z` on the Postgres init bind mount and `:z` (shared) on `infra/logs` for rootless Podman + SELinux compatibility on Linux.
