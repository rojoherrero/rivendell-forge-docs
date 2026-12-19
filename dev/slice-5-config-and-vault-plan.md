# Slice 5 — Externalized YAML Configuration & OpenBao Secrets Vault

> **Status:** Planned (Design Locked via `/grill-me` on 2026-12-18)  
> **Scope:** `rivendell-forge-docs` (`infra/` + new ADR 0011), `rivendell-forge-identity` (Go), `rivendell-forge-smiths` (Rust), `rivendell-forge-materials` (Swift 6)  
> **Goal:** Eliminate all hardcoded secret fallbacks and scattered operational constants across Go, Rust, and Swift services by introducing typed per-service YAML configuration (`config/default.yaml` + env overlay) paired with **OpenBao** + one-shot **OpenBao Agent** rendering secrets into isolated RAM-backed `tmpfs` volumes (`/run/secrets/*`).

---

## 1. Locked Architectural Decisions

1. **Secrets Engine — OpenBao (`quay.io/openbao/openbao`):**
   - Open-source Linux Foundation MPL-2.0 fork of HashiCorp Vault (100% Vault KV v2 / AppRole / Agent HTTP API compatible, ~35 MB RAM idle, Web UI on `127.0.0.1:8200`).
   - Runs in real server mode with a persistent volume (`openbao_data`, Raft/file storage) so generated secrets (including a persistent Ed25519 `jwt_signing_private_key`) survive container restarts.
   - `./up.sh --reset` wipes `openbao_data` alongside Postgres/NATS volumes to regenerate a fresh set of dev secrets cleanly.

2. **Vault-Agnostic Service Consumption (`*_FILE` in Isolated `tmpfs` Volumes):**
   - Services **never** embed Vault SDKs or Vault HTTP auth code; they remain 100% Vault-agnostic (matching Kubernetes Secret mounts, Podman/Docker Secrets, and Postgres's native `POSTGRES_PASSWORD_FILE`).
   - One-shot `openbao-init` + `openbao-agent` (`exit_after_auth = true`) runs on stack startup and exits immediately with zero persistent sidecar overhead:
     1. Auto-initializes & unseals OpenBao on first boot (dev bootstrap key persisted in `openbao_data`).
     2. Enables KV v2 (`secret/`), writes least-privilege HCL policies (`postgres`, `identity`, `smiths`, `materials`), enables AppRole auth, and creates per-service AppRoles.
     3. Seeds missing secrets idempotently: **auto-generated strong random** Postgres admin & per-service DB passwords, an auto-generated persistent Ed25519 PKCS#8 PEM `jwt_signing_private_key`, and `bootstrap_steward_password` seeded from `BOOTSTRAP_STEWARD_PASSWORD` (default `mithril-steward-secret` for ergonomic local browser login).
     4. Renders each service's secrets via OpenBao Agent (`exit_after_auth = true`) into its own dedicated RAM-backed named `tmpfs` volume (`secrets_postgres`, `secrets_identity`, `secrets_smiths`, `secrets_materials`) with `0400` permissions aligned to rootless Podman `keep-id:uid=65532,gid=65532` (never printing the dev root token in default `./up.sh` logs; retrieved on demand via `infra/bao-token.sh`).
   - Each microservice container mounts **only its own** `secrets_<service>` volume read-only (`:ro`) at `/run/secrets`:
     - `postgres`: `/run/secrets/postgres_password`, `/run/secrets/identity_db_password`, `/run/secrets/smiths_db_password`, `/run/secrets/materials_db_password` (used by `POSTGRES_PASSWORD_FILE` and `01-init-schemas.sh`).
     - `identity`: `/run/secrets/db_password`, `/run/secrets/jwt_signing_private_key`, `/run/secrets/bootstrap_steward_password`.
     - `smiths`: `/run/secrets/db_password`.
     - `materials`: `/run/secrets/db_password`.
   - Defense-in-depth: `smiths` and `materials` physically cannot access `identity`'s JWT private key or another service's DB password.

3. **Non-Secret YAML Configuration & Strict Precedence:**
   - Each service repo ships a checked-in **`config/default.yaml`** (baked into the container image at `/etc/forge/default.yaml` or read relative to working dir) containing **all non-secret defaults & tuning parameters**:
     - Server ports (`http`, `grpc`), read/write/shutdown timeouts.
     - Database non-secret fields (`host`, `port`, `name`, `user`, `ssl_mode`, `max_connections`).
     - NATS (`url`, stream names, consumer name, `max_deliver`, `nak_delay`).
     - Outbox relay (`poll_interval`, `batch_size`, `publish_timeout`, `base_backoff`, `max_backoff`).
     - Auth / JWKS (`issuer`, `audience`, `key_id`, `access_token_ttl`, `refresh_token_ttl`, `jwks_url`, `jwks_cache_ttl`, `jwks_min_refresh_interval`, `jwt_leeway`).
     - Domain/service tuning (`seed_default_materials`, `reservation_sweep_interval`, `reservation_default_ttl`, `log_dir`).
   - `infra/compose.yml` mounts a thin environment overlay (`infra/config/<service>.yaml` → `/etc/forge/config.yaml` via `CONFIG_FILE`).
   - **Strict precedence (lowest → highest):**
     1. `config/default.yaml` (service defaults)
     2. `CONFIG_FILE` overlay (e.g., `infra/config/<service>.yaml` for Compose container hostnames like `postgres`, `nats`, `identity`)
     3. Explicit environment variables (`PORT`, `DATABASE_URL`, `NATS_URL`, etc.)
     4. `*_FILE` secret files (trimmed single/multi-line file contents; e.g., `DATABASE_PASSWORD_FILE`, `JWT_SIGNING_PRIVATE_KEY_FILE`, `BOOTSTRAP_STEWARD_PASSWORD_FILE`)
   - **Strict YAML decoding & fail-fast secret validation:**
     - Reject unknown/misspelled YAML keys (`KnownFields(true)` in Go, `#[serde(deny_unknown_fields)]` in Rust, explicit key validation in Swift) and validate numeric/duration bounds on startup.
     - Remove all hardcoded fallback passwords from Go, Rust, and Swift source code (`identity_dev_pass`, `smiths_dev_pass`, `materials_dev_pass`); fail fast if neither `DATABASE_URL` nor `DATABASE_PASSWORD` / `DATABASE_PASSWORD_FILE` is supplied.
     - In `identity`, fail fast by default if `JWT_SIGNING_PRIVATE_KEY` / `JWT_SIGNING_PRIVATE_KEY_FILE` is missing (`auth.allow_ephemeral_jwt_key: false`), with explicit opt-in (`ALLOW_EPHEMERAL_JWT_KEY=true`) for ad-hoc local dev/tests.

4. **Test & Local Dev Ergonomics:**
   - Unit tests (`make test`, `make coverage`) and isolated integration tests (`make test-integration` via `infra/compose.test.yml`) remain **100% OpenBao-free** — they pass test DB URLs / secrets via env vars or in-memory test fixtures.
   - `./up.sh` remains zero-touch (auto-boots OpenBao + `openbao-init` + renders `tmpfs` secrets before Postgres & microservices start).

---

## 2. Per-Repo Implementation Breakdown

### 5.1 — Docs & Infrastructure (`rivendell-forge-docs`)
- [x] Write **ADR 0011 — Externalized YAML Configuration & OpenBao Secrets Vault** (`docs/adr/0011-config-and-secrets-vault.md`).
- [x] Add `openbao` + one-shot `openbao-init` (with HCL policies, AppRoles, and `openbao-agent` templates) + per-service `tmpfs` secret volumes (`secrets_postgres`, `secrets_identity`, `secrets_smiths`, `secrets_materials`) to `infra/compose.yml`.
- [x] Update `infra/postgres/init/01-init-schemas.sh` to read `*_DB_PASSWORD_FILE` (falling back to `*_DB_PASSWORD` env var so `compose.test.yml` keeps working unchanged!).
- [x] Add `infra/config/{identity,smiths,materials}.yaml` Compose environment overlays and remove plaintext passwords from `infra/compose.yml`.
- [x] Add `infra/bao-token.sh`, update `infra/up.sh` & `infra/down.sh` (`--reset` also clears `rivendell-forge_openbao_data`), and update `infra/README.md` (document OpenBao UI on `http://localhost:8200`, `bao-token.sh`, and secret layout).

### 5.2 — `rivendell-forge-identity` (Go)
- [x] Add `gopkg.in/yaml.v3` + `config/default.yaml` (baked into `Containerfile`).
- [x] Refactor `cmd/identity/config.go` into `internal/config` to load `default.yaml` → `CONFIG_FILE` → env → `*_FILE` (`DATABASE_PASSWORD_FILE`, `JWT_SIGNING_PRIVATE_KEY_FILE`, `BOOTSTRAP_STEWARD_PASSWORD_FILE`), assemble URL-encoded `DATABASE_URL`, wire Outbox/HTTP/DB pool/NATS/JWT/logging tuning from config, and remove hardcoded fallback passwords.
- [x] Expand unit tests (`internal/config/{loader,env,validate,schema}_test.go`, `cmd/identity/config_test.go`, adapter option tests) and verify `make vet`, `make test`, `make coverage`, `make test-integration`, and OpenBao container smoke test.

### 5.3 — `rivendell-forge-smiths` (Rust)
- [x] Add `serde_yaml_ng` + `url` + `config/default.yaml` (baked into `Containerfile`).
- [x] Refactor `src/config.rs` into `src/config/` to load `default.yaml` → `CONFIG_FILE` → env → `*_FILE` (`DATABASE_PASSWORD_FILE`), wire `OutboxRelayConfig`, DB pool `max_connections`, `server.shutdown_timeout`, `logging.level`, and `jwks` (`jwt_leeway` + `jwks_http_timeout`, split into `jwks/{mod,cache}.rs`) from config, and remove hardcoded fallback password.
- [x] Add split unit tests in `src/config/tests/` and verify `make fmt`, `make lint`, `make test`, `make coverage`, `make test-integration`, and OpenBao + `identity` container smoke test.

### 5.4 — `rivendell-forge-materials` (Swift 6)
- [ ] Add `Yams` + `config/default.yaml` (bundled/copied into `Containerfile`).
- [ ] Refactor `Sources/MaterialsCore/Config.swift` to load `default.yaml` → `CONFIG_FILE` → env → `*_FILE` (`DATABASE_PASSWORD_FILE`), wire Outbox relay & reservation TTL/sweeper tuning from config, and remove hardcoded fallback password.
- [ ] Expand unit tests in `Tests/MaterialsTests/InfrastructureTests.swift` and verify `make test`, `make coverage`, `make test-integration`.

### 5.5 — Full-Stack Verification
- [ ] Verify `./up.sh --reset` boots OpenBao → renders isolated `tmpfs` secrets → initializes Postgres via `*_PASSWORD_FILE` → boots `identity`, `smiths`, `materials`, `web`, `gateway` cleanly with zero plaintext passwords in `compose.yml`.
- [ ] Verify restarting `identity` preserves the same Ed25519 JWT signing key from OpenBao (existing access tokens remain valid across restart!).
- [ ] Verify `smiths` container cannot see `/run/secrets/jwt_signing_private_key` or `identity`'s DB password.
- [ ] Verify all 3 `make test-integration` suites still pass Vault-free against `compose.test.yml`.
