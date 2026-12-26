# Local Infrastructure (`infra/`)

Shared Podman Compose setup for running **OpenBao** (`quay.io/openbao/openbao:2`), **PostgreSQL** (`postgres:17-alpine`), **NATS JetStream** (`nats:2-scratch`), the microservices (`identity`, `smiths`, `materials`, `commissions`), the Microfrontend Staff Console (**`web`** Host App Shell + **`mf-inventory`** + **`mf-workforce`** + Go+WASM **`mf-commerce`** remotes on rootless Rust `joseluisq/static-web-server:3.0.0-beta.6`, `:8080`, ~9.8–17.2 MB each), and the single-origin **Rust Edge Gateway & Lean BFF** (`rivendell-forge-gateway`, `http://localhost:8080`, 7.58 MB `distroless`).

## Quickstart

```bash
cd infra
cp .env.example .env   # optional — compose.yml has local defaults
./up.sh                # rebuild all service images (--network=host) and start stack
# Open http://localhost:8080 (seeded steward: elrond@rivendell.elf / mithril-steward-secret)
```

Convenience scripts in `infra/`:
- `./up.sh` — cleanly rebuilds all images (`--network=host`) and starts/restarts the stack without `crun exec.fifo` errors (`--observability` to also start Grafana LGTM and enable OTLP distributed tracing + centralized structured logs, `--no-cache` for a clean cold recompile, `--no-build` to skip rebuilding, `--reset` to wipe dev OpenBao/Postgres/NATS/LGTM volumes first, `--logs` to follow logs).
- `./down.sh` — stop and remove stack containers & network (`--reset` to also wipe dev OpenBao/Postgres/NATS/LGTM volumes).
- `./bao-token.sh` — prints the local dev OpenBao root token from `rivendell-forge_openbao_data` on demand (never logged during `./up.sh`).

### Default App Login (Seeded Steward)

| Field | Default Value | Where Configured |
| --- | --- | --- |
| **URL** | `http://localhost:8080` | `rivendell-forge-gateway` (Rust Edge Gateway & Lean BFF — `/bff/auth/*`, `/bff/health`) |
| **Email / Username** | `elrond@rivendell.elf` | `infra/config/identity.yaml` (`bootstrap.steward_email`) |
| **Password** | `mithril-steward-secret` | Seeded into OpenBao (`secret/forge/identity`); override via `BOOTSTRAP_STEWARD_PASSWORD` before first boot / `--reset` |
| **Role** | `steward` | — |

Verify health through the Gateway:

```bash
# Aggregated readiness & individual service probes via rivendell-forge-gateway (:8080)
curl -s http://localhost:8080/bff/health | jq .
curl -s http://localhost:8080/health/identity
curl -s http://localhost:8080/health/smiths
curl -s http://localhost:8080/health/materials
curl -s http://localhost:8080/health/commissions

# BFF session check (returns 401 when signed out; sign in via POST /bff/auth/login or UI)
curl -s -i http://localhost:8080/bff/auth/session

# OpenBao status (unsealed & initialized)
curl -s http://127.0.0.1:8200/v1/sys/health | jq .

# Postgres
podman-compose exec postgres pg_isready -U forge_admin -d rivendell_forge

# NATS JetStream monitoring endpoint
curl -s http://localhost:8222/healthz
curl -s http://localhost:8222/jsz
```

Reset data volumes (re-runs OpenBao bootstrap + Postgres init scripts with fresh random secrets):

```bash
cd infra && ./up.sh --reset
```

## Secrets Vault (OpenBao) & Per-Service Configuration

See [ADR 0011](../docs/adr/0011-config-and-secrets-vault.md) for the full design.

### OpenBao Web UI & CLI

- **Web UI:** `http://localhost:8200` *(bound to `127.0.0.1` only)*
- **Retrieve local dev root token on demand:**
  ```bash
  cd infra
  ./bao-token.sh
  ```
- **Inspect secrets via CLI:**
  ```bash
  podman exec -e BAO_ADDR=http://127.0.0.1:8200 -e BAO_TOKEN="$(./bao-token.sh)" \
    rivendell-forge_openbao_1 bao kv get secret/forge/identity
  ```

### Secret Layout & Per-Service Isolation

On startup, the one-shot `openbao-init` container auto-initializes and unseals OpenBao (persisted in `openbao_data`), seeds missing secrets idempotently, and runs one-shot `bao agent` (`exit_after_auth = true`) per service using least-privilege AppRoles. Each service mounts **only its own** RAM-backed `tmpfs` volume read-only at `/run/secrets`:

| Service | OpenBao KV v2 Path | AppRole Policy | Rendered `/run/secrets/*` (`0400`) |
| --- | --- | --- | --- |
| `postgres` | `secret/forge/postgres` | `postgres-policy` | `postgres_password`, `identity_db_password`, `smiths_db_password`, `materials_db_password`, `commissions_db_password` |
| `identity` | `secret/forge/identity` | `identity-policy` | `db_password`, `jwt_signing_private_key`, `bootstrap_steward_password` |
| `smiths` | `secret/forge/smiths` | `smiths-policy` | `db_password` |
| `materials` | `secret/forge/materials` | `materials-policy` | `db_password` |
| `commissions` | `secret/forge/commissions` | `commissions-policy` | `db_password` |
| `gateway` | `secret/forge/gateway` | `gateway-policy` | `session_key` (32-byte AES-256-GCM BFF cookie key) |

> **Why `openbao` mounts `/run/secrets-hold/*:ro`:** In Linux/Podman, a named `tmpfs` volume is unmounted (and wiped) if its active mount count reaches `0`. Holding a read-only reference on the long-lived `openbao` container keeps all six `tmpfs` volumes (`secrets_postgres`, `secrets_identity`, `secrets_smiths`, `secrets_materials`, `secrets_commissions`, `secrets_gateway`) mounted after one-shot `openbao-init` exits and across individual service restarts (e.g., `podman-compose restart identity`).

### Non-Secret YAML Overlays (`infra/config/`)

Each service ships its own `config/default.yaml` (baked into `/etc/forge/default.yaml`). Compose mounts a thin environment overlay read-only at `/etc/forge/config.yaml` (`CONFIG_FILE`):

- `infra/config/identity.yaml`
- `infra/config/smiths.yaml`
- `infra/config/materials.yaml`
- `infra/config/commissions.yaml`
- `infra/config/gateway.yaml`

Secrets are never placed in YAML files; they are injected exclusively via `*_FILE` environment variables pointing to `/run/secrets/*`.

### Running a Service Locally Against Compose Postgres

Because Postgres passwords are randomly generated by OpenBao, fetch a service's current local DB password on demand if you run a binary outside Compose (see [postgres/README.md](postgres/README.md) for connecting with DBeaver or `psql`):

```bash
cd infra
export DATABASE_PASSWORD="$(podman exec -e BAO_ADDR=http://127.0.0.1:8200 -e BAO_TOKEN="$(./bao-token.sh)" \
  rivendell-forge_openbao_1 bao kv get -field=db_password secret/forge/identity)"
```

## Ephemeral Integration Test Stack (`compose.test.yml`)

Each backend microservice (`identity`, `smiths`, `materials`, `commissions`) runs `make test-integration` against an isolated, **RAM-backed (`tmpfs`), volume-free, OpenBao-free** Compose stack (`rivendell-forge-test`) on non-conflicting localhost ports so integration tests never depend on or wipe the main development database:

- **`postgres-test`** (`postgres:17-alpine`) on **`127.0.0.1:5433`** (reuses `./postgres/init/01-init-schemas.sh` via `*_DB_PASSWORD` env vars)
- **`nats-test`** (`nats:2-scratch`, JetStream enabled) on **`127.0.0.1:4223`** (client) & **`127.0.0.1:8223`** (HTTP `/healthz`)

The shared wrapper `infra/run-with-test-infra.sh` handles startup, TCP readiness checks, and `trap ... EXIT` teardown automatically. Optional debug flags:

```bash
KEEP_TEST_INFRA=1 make test-integration   # leave test stack up after tests finish
SKIP_TEST_INFRA=1 make test-integration   # reuse already-running test stack (or custom DATABASE_URL/NATS_URL)
```

## Centralized Traces & Structured Logs (Opt-In Grafana LGTM — ADR 0012)

OpenTelemetry traces and OTLP structured logs are **opt-in** so the default dev loop stays lightweight with zero exporter errors when observability is off:

```bash
cd infra
./up.sh --observability        # starts Grafana LGTM + enables OTLP traces & logs on gateway, identity, smiths, materials, commissions
# Open Grafana UI at http://localhost:3000 (Explore / Drilldown: Tempo Traces + Loki Logs + Prometheus)
```

- **Grafana UI:** `http://127.0.0.1:3000` (`--profile observability` only; anonymous local Admin access enabled)
- **Persistent telemetry storage:** Named volume `lgtm_data` mounted at `/data` persists Tempo traces, Loki logs, Prometheus metrics, and Grafana state across restarts (wiped only on `./up.sh --reset` or `./down.sh --reset`).
- **OTLP receivers (loopback only):** `127.0.0.1:4318` (HTTP/Protobuf, used by `rivendell-forge-gateway` + `identity`, `smiths`, `materials`, `commissions` → `http://otel-lgtm:4318` for `/v1/traces` and `/v1/logs`) and `127.0.0.1:4317` (gRPC, available for optional local OTLP/gRPC clients)
- **Log correlation:** When observability is active, backend services export structured logs via OTLP/HTTP to Loki (correlated with Tempo traces in Grafana Explore) *and* keep writing daily JSONL files to `infra/logs/` enriched with top-level `trace_id` and `span_id` fields.
- **Returning to default mode:** Run `./up.sh --no-build` (or `./down.sh`) — `otel-lgtm` stops cleanly (preserving `lgtm_data`) and all services revert to silent no-op OTLP and local-only JSONL logs.

## Local Log Files (`infra/logs/`)

Application services and the Rust Edge Gateway (`identity`, `smiths`, `materials`, `commissions`, `gateway`) configure `logging.dir: /var/log/forge` in `infra/config/<service>.yaml` (bind-mounted from `infra/logs/` with `:z` + `keep-id:uid=65532,gid=65532` for rootless Podman `nonroot` compatibility). They tee pure structured JSON lines to both `stdout` (so `podman-compose logs` still works) and daily UTC-rolled files (`<service>-YYYY-MM-DD.log`):

- `infra/logs/identity-YYYY-MM-DD.log` *(pure JSONL, rolls automatically at UTC midnight)*
- `infra/logs/smiths-YYYY-MM-DD.log` *(pure JSONL, rolls automatically at UTC midnight)*
- `infra/logs/materials-YYYY-MM-DD.log` *(pure JSONL, rolls automatically at UTC midnight)*
- `infra/logs/commissions-YYYY-MM-DD.log` *(pure JSONL, rolls automatically at UTC midnight)*
- `infra/logs/gateway-YYYY-MM-DD.log` *(pure JSONL, rolls automatically at UTC midnight)*

Infrastructure and static-frontend containers (`openbao`, `openbao-init`, `postgres`, `nats`, `otel-lgtm` when enabled, `web`, `mf-inventory`, `mf-workforce`, `mf-commerce`) use Podman's `k8s-file` log driver (`max-size: 10mb`):

- `infra/logs/openbao.log`
- `infra/logs/openbao-init.log`
- `infra/logs/postgres.log`
- `infra/logs/nats.log`
- `infra/logs/otel-lgtm.log` *(only with `--observability`)*
- `infra/logs/web.log`
- `infra/logs/mf-inventory.log`
- `infra/logs/mf-workforce.log`
- `infra/logs/mf-commerce.log`

Useful commands:

```bash
# Follow today's service logs directly with jq
tail -f infra/logs/gateway-$(date -u +%F).log | jq .
tail -f infra/logs/identity-$(date -u +%F).log | jq .
tail -f infra/logs/smiths-$(date -u +%F).log | jq .
tail -f infra/logs/materials-$(date -u +%F).log | jq .
tail -f infra/logs/commissions-$(date -u +%F).log | jq .

# Rebuild and recreate services
cd infra && ./up.sh
```

> **Note:** `compose.yml` and `compose.test.yml` use `:ro,z` (shared read-only) on bind mounts and `:z` (shared) on `infra/logs` so both stacks coexist safely under rootless Podman + SELinux on Linux.
