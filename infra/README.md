# Local Infrastructure (`infra/`)

Shared Podman Compose setup for running **PostgreSQL** (`postgres:17-alpine`), **NATS JetStream** (`nats:2-scratch`), the microservices (`identity`, `smiths`, `materials`), **Forge Web UI** (`web`), and the single-origin **Caddy Gateway** (`http://localhost:8080`).

## Quickstart

```bash
cd infra
cp .env.example .env   # optional — compose.yml has local defaults
./up.sh                # rebuild all service images (--network=host) and start stack
# Open http://localhost:8080 (seeded steward: elrond@rivendell.elf / mithril-steward-secret)
```

Convenience scripts in `infra/`:
- `./up.sh` — cleanly rebuilds all images (`--network=host`) and starts/restarts the stack without `crun exec.fifo` errors (`--no-cache` for a clean cold recompile, `--no-build` to skip rebuilding, `--reset` to wipe dev Postgres/NATS volumes first, `--logs` to follow logs).
- `./down.sh` — stop and remove stack containers & network (`--reset` to also wipe dev Postgres/NATS volumes).

### Default App Login (Seeded Steward)

| Field | Default Value | Env Override |
| --- | --- | --- |
| **URL** | `http://localhost:8080` | — |
| **Email / Username** | `elrond@rivendell.elf` | `BOOTSTRAP_STEWARD_EMAIL` |
| **Password** | `mithril-steward-secret` | `BOOTSTRAP_STEWARD_PASSWORD` |
| **Role** | `steward` | — |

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

## Ephemeral Integration Test Stack (`compose.test.yml`)

Each backend microservice (`identity`, `smiths`, `materials`) runs `make test-integration` against an isolated, **RAM-backed (`tmpfs`), volume-free** Compose stack (`rivendell-forge-test`) on non-conflicting localhost ports so integration tests never depend on or wipe the main development database:

- **`postgres-test`** (`postgres:17-alpine`) on **`127.0.0.1:5433`** (reuses `./postgres/init/01-init-schemas.sh`)
- **`nats-test`** (`nats:2-scratch`, JetStream enabled) on **`127.0.0.1:4223`** (client) & **`127.0.0.1:8223`** (HTTP `/healthz`)

The shared wrapper `infra/run-with-test-infra.sh` handles startup, TCP readiness checks, and `trap ... EXIT` teardown automatically. Optional debug flags:

```bash
KEEP_TEST_INFRA=1 make test-integration   # leave test stack up after tests finish
SKIP_TEST_INFRA=1 make test-integration   # reuse already-running test stack (or custom DATABASE_URL/NATS_URL)
```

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

> **Note:** `compose.yml` and `compose.test.yml` use `:ro,z` (shared read-only) on the Postgres init bind mount and `:z` (shared) on `infra/logs` so both stacks coexist safely under rootless Podman + SELinux on Linux.
