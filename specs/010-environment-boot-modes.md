# Slice 21 Spec — Environment-Scoped Boot Modes & Selective Local Dev

> **Status:** Implemented (2026-12-29) *(Decisions locked in [ADR 0017](../adr/0017-environment-scoped-boot-modes.md), extending [ADR 0011](../adr/0011-config-and-secrets-vault.md))*  
> **Depends on:** [ADR 0004](../adr/0004-local-infra-and-messaging-reliability.md), [ADR 0011](../adr/0011-config-and-secrets-vault.md), [ADR 0012](../adr/0012-opentelemetry-and-distributed-observability.md), [ADR 0014](../adr/0014-edge-gateway-and-lean-bff.md), [ADR 0017](../adr/0017-environment-scoped-boot-modes.md).

---

## 1. Goals

1. Split `infra/compose.yml` into a secrets-agnostic base file paired with two environment overlays under the shared `rivendell-forge` Compose project:
   - **`infra/compose.local.yml`** *(default)* — zero OpenBao containers; deterministic local dev DB credentials + persistent auto-generated cryptographic keys (`infra/.local-secrets/`).
   - **`infra/compose.prod.yml`** — full OpenBao + one-shot `openbao-init` + 6 isolated `tmpfs` `/run/secrets` volumes (preserving ADR 0011 parity while keeping `http://localhost:8080` browser-testable).
2. Isolate persistent data volumes per environment (`postgres_data_local` / `nats_data_local` vs `openbao_data` / `postgres_data_prod` / `nats_data_prod`) so developers can switch `--env local` ↔ `--env prod` freely without Postgres password auth drift.
3. Upgrade `infra/up.sh` and `infra/down.sh` with `--local` (default) / `--prod` (aliases `--env local|prod`), orthogonal `--observability`, `--deps-only` (`postgres` + `nats` [+ `otel-lgtm`]), selective service boot (`--service <name>` / positional service names), idempotent `infra/.local-secrets/` key generation, and env-scoped `--reset`.
4. Add thin `make run-local` targets in active backend repositories (`identity`, `smiths`, `commissions`, `gateway`) pre-wired to the deterministic local credentials and `../rivendell-forge-docs/infra/.local-secrets/`.
5. Require **zero changes** to Go, Rust, or Swift application binaries (preserving frozen Swift `materials` untouched ahead of Slice 12).

## 2. Non-Goals

- Adding `FORGE_ENV` / hardcoded dev fallback passwords inside service binaries (ADR 0011 fail-fast semantics remain mandatory).
- Hardening `compose.prod.yml` with TLS termination or `cookie_secure: true` (local prod-parity testing still runs over `http://localhost:8080`).
- Creating standalone per-repo `compose.dev.yml` stacks (deferred/rejected in favor of centralized selective boot + `make run-local`).
- Touching frozen Swift `rivendell-forge-materials` (`make run-local` will be built into Slice 12's Rust rewrite from day one).

---

## 3. Compose File Topology & Secret Injection Matrix

| File | Role | Volumes Owned |
| --- | --- | --- |
| `infra/compose.yml` | Secrets-agnostic base (`postgres`, `nats`, `otel-lgtm` profile, `identity`, `smiths`, `materials`, `commissions`, `web`, `mf-*`, `gateway`) | `lgtm_data` |
| `infra/compose.local.yml` | Default local dev overlay (no OpenBao) | `postgres_data_local`, `nats_data_local` |
| `infra/compose.prod.yml` | OpenBao vault + `tmpfs` `/run/secrets` overlay | `openbao_data`, `postgres_data_prod`, `nats_data_prod`, `secrets_{postgres,identity,smiths,materials,commissions,gateway}` |

### Secret Sources by Mode

| Service | `--env local` (`compose.local.yml`) | `--env prod` (`compose.prod.yml`) |
| --- | --- | --- |
| `postgres` | Env vars: `POSTGRES_PASSWORD=${POSTGRES_PASSWORD:-forge_admin_dev}`, `IDENTITY_DB_PASSWORD=${IDENTITY_DB_PASSWORD:-identity_dev_pass}`, `SMITHS_DB_PASSWORD=${SMITHS_DB_PASSWORD:-smiths_dev_pass}`, `MATERIALS_DB_PASSWORD=${MATERIALS_DB_PASSWORD:-materials_dev_pass}`, `COMMISSIONS_DB_PASSWORD=${COMMISSIONS_DB_PASSWORD:-commissions_dev_pass}` | `*_FILE` pointing to `/run/secrets/*` (`secrets_postgres` `tmpfs`) |
| `identity` | `DATABASE_PASSWORD=${IDENTITY_DB_PASSWORD:-identity_dev_pass}`, `BOOTSTRAP_STEWARD_PASSWORD=${BOOTSTRAP_STEWARD_PASSWORD:-mithril-steward-secret}`, `JWT_SIGNING_PRIVATE_KEY_FILE=/run/secrets/jwt_signing_private_key` (bind mount `./.local-secrets/jwt_signing_private_key:ro,z`) | `*_FILE` pointing to `/run/secrets/*` (`secrets_identity` `tmpfs`) |
| `smiths` | `DATABASE_PASSWORD=${SMITHS_DB_PASSWORD:-smiths_dev_pass}` | `DATABASE_PASSWORD_FILE=/run/secrets/db_password` (`secrets_smiths` `tmpfs`) |
| `materials` | `DATABASE_PASSWORD=${MATERIALS_DB_PASSWORD:-materials_dev_pass}` | `DATABASE_PASSWORD_FILE=/run/secrets/db_password` (`secrets_materials` `tmpfs`) |
| `commissions` | `DATABASE_PASSWORD=${COMMISSIONS_DB_PASSWORD:-commissions_dev_pass}` | `DATABASE_PASSWORD_FILE=/run/secrets/db_password` (`secrets_commissions` `tmpfs`) |
| `gateway` | `SESSION_KEY_FILE=/run/secrets/session_key` (bind mount `./.local-secrets/session_key:ro,z`) | `SESSION_KEY_FILE=/run/secrets/session_key` (`secrets_gateway` `tmpfs`) |

---

## 4. Local Cryptographic Secrets (`infra/.local-secrets/`)

- Directory `infra/.local-secrets/` is **gitignored** (never committed).
- Generated idempotently by `infra/up.sh` whenever `--env local` runs (including `--deps-only`):
  1. `infra/.local-secrets/jwt_signing_private_key` — valid RFC 8410 Ed25519 PKCS#8 PEM (`-----BEGIN PRIVATE KEY-----` ... `-----END PRIVATE KEY-----`), permissions `0600`.
  2. `infra/.local-secrets/session_key` — 32 random bytes encoded as standard base64 (256-bit AES-256-GCM key), permissions `0600`.
- Rootless Podman compatibility: `identity` and `gateway` use `userns_mode: keep-id:uid=65532,gid=65532`, which maps container UID `65532` to the host UID that owns `infra/.local-secrets/*`, allowing read-only `:ro,z` access while remaining `0600` on the host.
- Persisted across normal `./down.sh` / `./up.sh` cycles so browser cookies and JWTs survive restarts; removed only on `--reset`.

---

## 5. CLI Contract (`infra/up.sh` & `infra/down.sh`)

### `infra/up.sh`
- `--local` *(default)* / `--prod` *(aliases: `--env local|prod`)* — selects `compose.local.yml` or `compose.prod.yml`. Rejects unknown `--env` values with exit code `1`.
- `--observability` — enables `--profile observability` (`otel-lgtm`) and exports `OTEL_EXPORTER_OTLP_ENDPOINT=http://otel-lgtm:4318` in either mode.
- `--deps-only` — starts only `postgres` and `nats` (plus `otel-lgtm` if `--observability`), skips image builds by default, and ensures `infra/.local-secrets/` exists in `local` mode. Incompatible with `--env prod` unless OpenBao is also started (in `--env prod --deps-only`, starts `openbao`, `openbao-init`, `postgres`, `nats`).
- `--service <name>` *(repeatable, or positional service names)* — passes target services to `podman-compose up -d` so Compose resolves only that service's `depends_on` graph.
- `--no-build`, `--no-cache`, `--logs` — preserved as before.
- `--reset` — wipes volumes belonging to the selected `--env` (for `local`: `postgres_data_local`, `nats_data_local`, `infra/.local-secrets/`; for `prod`: `openbao_data`, `postgres_data_prod`, `nats_data_prod`, `secrets_*`; plus `lgtm_data` when `--observability` is active).

### `infra/down.sh`
- Tears down all active containers and network across `compose.yml` + both overlays + `observability` profile regardless of which mode was started.
- `--reset` with optional `--local` / `--prod` / `--all` *(aliases: `--env local|prod|all`; default: `all`)* — removes the targeted volumes (and `infra/.local-secrets/` for `local`/`all`).

---

## 6. Per-Repo `make run-local` Targets

| Repo | Required Local Env / Secret Wiring |
| --- | --- |
| `rivendell-forge-identity` | `DATABASE_PASSWORD=identity_dev_pass`, `BOOTSTRAP_STEWARD_EMAIL=elrond@rivendell.elf`, `BOOTSTRAP_STEWARD_PASSWORD=mithril-steward-secret`, `JWT_SIGNING_PRIVATE_KEY_FILE=../rivendell-forge-docs/infra/.local-secrets/jwt_signing_private_key` |
| `rivendell-forge-smiths` | `DATABASE_PASSWORD=smiths_dev_pass` |
| `rivendell-forge-commissions` | `DATABASE_PASSWORD=commissions_dev_pass` |
| `rivendell-forge-gateway` | `SESSION_KEY_FILE=../rivendell-forge-docs/infra/.local-secrets/session_key` |

All variables remain overridable on the command line (`DATABASE_PASSWORD=... make run-local`). Targets requiring `.local-secrets/*` fail fast with an actionable hint (`Run ../rivendell-forge-docs/infra/up.sh --deps-only first`) if the secret file does not yet exist.

---

## 7. Failure Modes & Edge Cases

- **Unknown `--env` value:** `up.sh` / `down.sh` exits non-zero with usage message before modifying running containers.
- **Missing `.local-secrets/` before manual `podman-compose -f compose.yml -f compose.local.yml up`:** `up.sh` always creates the files before invoking `podman-compose` so Podman never auto-creates empty directories at bind-mount paths.
- **Switching `--env local` → `--env prod` → `--env local` without `--reset`:** Because `up.sh` tears down the prior stack first and each mode uses separate Postgres/NATS volumes, containers rebind cleanly on `:5432`, `:4222`, and `:8080` with zero password mismatches.
- **Multi-file `podman-compose` merge correctness:** Both `-f compose.yml -f compose.local.yml config` and `-f compose.yml -f compose.prod.yml config` must produce valid merged YAML with intact `depends_on`, `volumes`, and `environment` blocks.

---

## 8. Acceptance Criteria

- [x] `podman-compose -f compose.yml -f compose.local.yml config` and `podman-compose -f compose.yml -f compose.prod.yml config` succeed cleanly with no orphaned OpenBao refs in `local` mode and full OpenBao/`tmpfs` isolation in `prod` mode.
- [x] `./up.sh` (`local` default) boots without `openbao`/`openbao-init`, passes `GET http://localhost:8080/bff/health`, succeeds on steward login (`POST /bff/auth/login`), and preserves session validity across `gateway`/`identity` restart.
- [x] `./up.sh --prod` boots with OpenBao + `tmpfs` `/run/secrets`, passes `GET /bff/health` and steward login, and works with `--observability`.
- [x] Switching `local` → `prod` → `local` without `--reset` succeeds with zero DB auth errors.
- [x] `./up.sh --deps-only` + `make run-local` verified on active backend repos (`identity`, `smiths`, `commissions`, `gateway`).
- [x] Zero modifications to Go/Rust/Swift application source code; existing unit/integration/coverage/mutation gates untouched.
