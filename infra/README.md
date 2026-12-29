# Local Infrastructure (`infra/`)

Shared Podman Compose setup for running **PostgreSQL** (`postgres:17-alpine`), **NATS JetStream** (`nats:2-scratch`), opt-in **OpenBao** (`quay.io/openbao/openbao:2`, `--prod`), opt-in **Grafana LGTM** (`--observability`), the microservices (`identity`, `smiths`, `materials`, `commissions`), the Microfrontend Staff Console (**`web`** Host App Shell + **`mf-inventory`** + **`mf-workforce`** + Go+WASM **`mf-commerce`** remotes on rootless Rust `joseluisq/static-web-server:3.0.0-beta.6`, `:8080`, ~9.8–17.2 MB each), and the single-origin **Rust Edge Gateway & Lean BFF** (`rivendell-forge-gateway`, `http://localhost:8080`, 7.58 MB `distroless`).

See [ADR 0017](../adr/0017-environment-scoped-boot-modes.md) and [ADR 0011](../adr/0011-config-and-secrets-vault.md) for the environment-scoped Compose boot and secrets architecture.

## Quickstart

```bash
cd infra
cp .env.example .env      # optional — compose.local.yml has deterministic local defaults
./up.sh                   # default: --env local (no OpenBao), rebuilds images & starts stack
# Open http://localhost:8080 (seeded steward: elrond@rivendell.elf / mithril-steward-secret)
```

### Boot Modes & Common Workflows

```bash
# Default lightweight local mode (no OpenBao; deterministic DB creds + infra/.local-secrets/)
./up.sh
./up.sh --no-build                   # restart local stack without rebuilding images

# Production-parity secrets mode (OpenBao + one-shot bao agent + isolated tmpfs /run/secrets)
./up.sh --prod
./up.sh --prod --observability       # OpenBao + Grafana LGTM (:3000)

# Host-native single-service development (`go run` / `cargo run` via `make run-local`)
./up.sh --deps-only                  # starts only postgres + nats & ensures infra/.local-secrets/
./up.sh --deps-only --observability  # postgres + nats + Grafana LGTM (:3000)

# Selective vertical-slice boot (starts target service + its Compose depends_on graph)
./up.sh --no-build --service smiths  # postgres + nats + identity + smiths
./up.sh --no-build identity smiths   # positional service names also work

# Clean teardown & env-scoped volume reset
./down.sh                            # stops active stack (local or prod), preserves all volumes
./down.sh --reset --local            # wipes only local Postgres/NATS volumes + infra/.local-secrets/
./down.sh --reset --prod             # wipes only prod OpenBao/Postgres/NATS/tmpfs secret volumes
./down.sh --reset                    # wipes all volumes across local, prod & LGTM
```

Convenience scripts in `infra/`:
- `./up.sh` — builds/starts the Compose stack using `compose.yml` + `compose.<env>.yml` (`--local` default / `--prod` [alias: `--env local|prod`], `--deps-only`, `--service <name>`, `--observability`, `--no-cache`, `--no-build`, `--reset`, `--logs`).
- `./down.sh` — stops and removes active containers & network regardless of mode (`--reset` with optional `--local|--prod|--all` [alias: `--env local|prod|all`]).
- `./bao-token.sh` — prints the `--prod` OpenBao root token from `rivendell-forge_openbao_data` on demand (never logged during `./up.sh --prod`).

### Default App Login (Seeded Steward)

| Field | Default Value | Where Configured |
| --- | --- | --- |
| **URL** | `http://localhost:8080` | `rivendell-forge-gateway` (Rust Edge Gateway & Lean BFF — `/bff/auth/*`, `/bff/health`) |
| **Email / Username** | `elrond@rivendell.elf` | `infra/config/identity.yaml` (`bootstrap.steward_email`) |
| **Password** | `mithril-steward-secret` | Default in `compose.local.yml` and seeded into OpenBao (`secret/forge/identity`) in `--env prod`; override via `BOOTSTRAP_STEWARD_PASSWORD` |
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

# OpenBao status (only when running `--env prod`)
curl -s http://127.0.0.1:8200/v1/sys/health | jq .

# Postgres
podman-compose exec postgres pg_isready -U forge_admin -d rivendell_forge

# NATS JetStream monitoring endpoint
curl -s http://localhost:8222/healthz
curl -s http://localhost:8222/jsz
```

## Environment-Scoped Secrets & Volume Isolation (ADR 0017)

| Mode | Compose Overlay | Secrets Delivery | Persistent Volumes |
| --- | --- | --- | --- |
| **`local`** *(default)* | `compose.local.yml` | Deterministic dev DB passwords (overridable via `infra/.env`) + auto-generated `0600` keys in gitignored `infra/.local-secrets/` (`jwt_signing_private_key`, `session_key`) | `postgres_data_local`, `nats_data_local` |
| **`prod`** | `compose.prod.yml` | OpenBao + one-shot `openbao-init` (`bao agent`) rendering per-service `0400` files into isolated `tmpfs` `/run/secrets` volumes | `openbao_data`, `postgres_data_prod`, `nats_data_prod` |

Because `local` and `prod` use separate persistent volumes under the shared `rivendell-forge` project, switching between `./up.sh` and `./up.sh --prod` tears down the prior containers cleanly and **never** triggers Postgres password drift.

### Local Mode (`--env local`, Default)

- **Zero OpenBao overhead:** Only Postgres, NATS, and the requested Forge services run.
- **Persistent local crypto keys (`infra/.local-secrets/`):** Generated once by `up.sh` (Ed25519 PKCS#8 PEM for `identity` and 32-byte base64 AES-256-GCM key for `gateway`), kept `0600`, gitignored, and mounted `:ro,z` so browser sessions and JWTs survive container restarts until `--reset`.
- **Host-native development (`--deps-only` + `make run-local`):** Run `./up.sh --deps-only` once, then run `make run-local` inside any active backend service repo (`identity`, `smiths`, `commissions`, `gateway`) with zero manual password lookups. See [postgres/README.md](postgres/README.md) for DBeaver / `psql` connection details.

### Production-Parity Vault Mode (`--prod`)

See [ADR 0011](../adr/0011-config-and-secrets-vault.md) for the full OpenBao design.

- **Web UI:** `http://localhost:8200` *(bound to `127.0.0.1` only; active only with `--env prod`)*
- **Retrieve OpenBao root token on demand:**
  ```bash
  cd infra
  ./bao-token.sh
  ```
- **Inspect secrets via CLI:**
  ```bash
  podman exec -e BAO_ADDR=http://127.0.0.1:8200 -e BAO_TOKEN="$(./bao-token.sh)" \
    rivendell-forge_openbao_1 bao kv get secret/forge/identity
  ```

On `--env prod` startup, the one-shot `openbao-init` container auto-initializes and unseals OpenBao (persisted in `openbao_data`), seeds missing secrets idempotently, and runs one-shot `bao agent` (`exit_after_auth = true`) per service using least-privilege AppRoles. Each service mounts **only its own** RAM-backed `tmpfs` volume read-only at `/run/secrets`:

| Service | OpenBao KV v2 Path | AppRole Policy | Rendered `/run/secrets/*` (`0400`) |
| --- | --- | --- | --- |
| `postgres` | `secret/forge/postgres` | `postgres-policy` | `postgres_password`, `identity_db_password`, `smiths_db_password`, `materials_db_password`, `commissions_db_password` |
| `identity` | `secret/forge/identity` | `identity-policy` | `db_password`, `jwt_signing_private_key`, `bootstrap_steward_password` |
| `smiths` | `secret/forge/smiths` | `smiths-policy` | `db_password` |
| `materials` | `secret/forge/materials` | `materials-policy` | `db_password` |
| `commissions` | `secret/forge/commissions` | `commissions-policy` | `db_password` |
| `gateway` | `secret/forge/gateway` | `gateway-policy` | `session_key` (32-byte AES-256-GCM BFF cookie key) |

> **Why `openbao` mounts `/run/secrets-hold/*:ro`:** In Linux/Podman, a named `tmpfs` volume is unmounted (and wiped) if its active mount count reaches `0`. Holding a read-only reference on the long-lived `openbao` container keeps all six `tmpfs` volumes mounted after one-shot `openbao-init` exits and across individual service restarts.

### Non-Secret YAML Overlays (`infra/config/`)

Each service ships its own `config/default.yaml` (baked into `/etc/forge/default.yaml`). Compose mounts a thin environment overlay read-only at `/etc/forge/config.yaml` (`CONFIG_FILE`):

- `infra/config/identity.yaml`
- `infra/config/smiths.yaml`
- `infra/config/materials.yaml`
- `infra/config/commissions.yaml`
- `infra/config/gateway.yaml`

Secrets are never placed in YAML files; they are injected exclusively via environment variables (`--env local`) or `*_FILE` paths pointing to `/run/secrets/*`.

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

OpenTelemetry traces and OTLP structured logs are **opt-in** and compose orthogonally with both `--env local` and `--env prod`:

```bash
cd infra
./up.sh --observability              # local mode + Grafana LGTM (:3000)
./up.sh --prod --observability       # prod OpenBao mode + Grafana LGTM (:3000)
```

- **Grafana UI:** `http://127.0.0.1:3000` (`--profile observability` only; anonymous local Admin access enabled)
- **Persistent telemetry storage:** Named volume `lgtm_data` mounted at `/data` persists Tempo traces, Loki logs, Prometheus metrics, and Grafana state across restarts (wiped on `./up.sh --observability --reset` or `./down.sh --reset`).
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

Infrastructure and static-frontend containers (`openbao` & `openbao-init` in `--env prod`, `postgres`, `nats`, `otel-lgtm` when enabled, `web`, `mf-inventory`, `mf-workforce`, `mf-commerce`) use Podman's `k8s-file` log driver (`max-size: 10mb`):

- `infra/logs/openbao.log` *(only with `--env prod`)*
- `infra/logs/openbao-init.log` *(only with `--env prod`)*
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

# Rebuild and recreate services (default local mode)
cd infra && ./up.sh
```

> **Note:** `compose.yml`, `compose.local.yml`, `compose.prod.yml`, and `compose.test.yml` use `:ro,z` (shared read-only) on bind mounts and `:z` (shared) on `infra/logs` so all stacks coexist safely under rootless Podman + SELinux on Linux.
