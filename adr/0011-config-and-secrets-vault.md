# ADR 0011: Externalized YAML Configuration and OpenBao Secrets Vault

- **Status:** Accepted *(Extended by [ADR 0017](0017-environment-scoped-boot-modes.md) — environment-scoped `local`/`prod` Compose boot modes)*
- **Date:** 2026-12-18

## Context

Through Slices 1–4, each microservice (`rivendell-forge-identity` in Go, `rivendell-forge-smiths` in Rust, and `rivendell-forge-materials` in Swift 6) loaded a small subset of environment variables with hardcoded fallback defaults directly in source code (`cmd/identity/config.go`, `src/config.rs`, `Sources/MaterialsCore/Config.swift`) and plaintext credentials in `infra/compose.yml`:

- **Hardcoded secret fallbacks:** Database passwords (`identity_dev_pass`, `smiths_dev_pass`, `materials_dev_pass`, `forge_admin_dev`) and `BOOTSTRAP_STEWARD_PASSWORD` were duplicated across source code and `compose.yml`.
- **Ephemeral JWT signing keys:** `identity` had no persisted `JWT_SIGNING_PRIVATE_KEY` in local Compose, generating a new Ed25519 key on every restart.
- **Scattered operational constants:** Database connection pool sizes, HTTP/NATS timeouts, Outbox relay poll/batch/backoff intervals, JWT leeway, and sweeper intervals were hardcoded across adapters instead of externally configurable.

Before adding OpenTelemetry (Slice 6) and new domain services (`commissions`, `treasury`, `procurement`, `lorekeeper`), we need a uniform, polyglot, zero-hardcoded-secrets configuration and secrets architecture that works identically across Go, Rust, Swift, and PostgreSQL without coupling application binaries to a proprietary Vault SDK.

## Decision

1. **Strict Separation of Non-Secret YAML Configuration from Secrets (`*_FILE`):**
   - **Format choice — YAML (`.yaml`):** Chosen over JSON (no comments) and TOML (weaker Swift 6 strict-concurrency library ecosystem) for human readability, inline comments, and native consistency with `compose.yml`, `buf.yaml`, `openapi/*.yaml`, and Kubernetes manifests.
   - **Polyglot YAML libraries:** Go uses `gopkg.in/yaml.v3`; Rust uses `serde_yml` (or `serde_yaml_ng`); Swift uses `Yams` (pure SwiftPM with bundled `CYaml`, zero host C system-library dependencies).
   - **File ownership & overlays:** Each service repository owns a checked-in **`config/default.yaml`** containing all non-secret defaults and operational tuning parameters, baked into its container image at `/etc/forge/default.yaml`. Environment-specific overrides (e.g., Compose container hostnames `postgres`, `nats`, `identity`, and `logging.dir`) live in thin YAML overlays (`rivendell-forge-docs/infra/config/<service>.yaml`) mounted read-only at `/etc/forge/config.yaml` and referenced via `CONFIG_FILE`.
   - **Shared schema sections:** Services use consistent top-level YAML blocks where applicable: `server`, `database` *(host, port, name, user, ssl_mode, max_connections — **never** `password`)*, `nats`, `outbox`, `auth` / `jwks`, `logging`, plus service-specific blocks (`bootstrap`, `materials`, etc.).
   - **Strict 4-layer precedence (lowest → highest):**
     1. `/etc/forge/default.yaml` *(or local `config/default.yaml`)*
     2. `CONFIG_FILE` YAML overlay
     3. Explicit environment variables (`PORT`, `DATABASE_URL`, `NATS_URL`, etc.)
     4. `*_FILE` secret file paths (`DATABASE_PASSWORD_FILE`, `JWT_SIGNING_PRIVATE_KEY_FILE`, `BOOTSTRAP_STEWARD_PASSWORD_FILE`), read and whitespace-trimmed from disk.
   - **Strict decoding, range validation, and fail-fast secrets:**
     - Reject unknown or misspelled YAML keys (`KnownFields(true)` in Go, `#[serde(deny_unknown_fields)]` in Rust, explicit allowed-key validation in Swift) and validate bounds (ports `1..=65535`, positive pool sizes/timeouts/intervals) so typos fail fast on startup rather than silently reverting to defaults.
     - Remove all hardcoded fallback passwords from Go, Rust, and Swift source code. Services must fail immediately on startup if required secrets (e.g., DB password when `DATABASE_URL` is not explicitly supplied) are missing.
     - In `identity`, fail fast by default if `JWT_SIGNING_PRIVATE_KEY` / `JWT_SIGNING_PRIVATE_KEY_FILE` is missing (`auth.allow_ephemeral_jwt_key: false`), allowing ephemeral key generation only when explicitly opted in (e.g., `ALLOW_EPHEMERAL_JWT_KEY=true` for ad-hoc local `go run` or tests).
     - Percent-encode passwords read from `DATABASE_PASSWORD_FILE` when assembling PostgreSQL connection URLs so arbitrary generated characters never break URI parsing.
     - The `--healthcheck` CLI flag resolves only `server.port` (before strict secret validation) so liveness probes remain lightweight and decoupled from secret files.

2. **Secrets Vault — OpenBao with One-Shot OpenBao Agent:**
   - Run **[OpenBao](https://openbao.org/)** (`quay.io/openbao/openbao`, Linux Foundation MPL-2.0 fork of HashiCorp Vault; 100% Vault KV v2 / AppRole / Agent HTTP API compatible) in `infra/compose.yml` backed by a persistent `openbao_data` volume (Raft/file storage) and exposing its local Web UI on `127.0.0.1:8200`.
   - Run a one-shot **`openbao-init`** container on stack startup that exits (`0`) once complete (zero persistent per-service sidecar agents):
     1. Auto-initializes and unseals OpenBao on first boot *(dev bootstrap convenience; unseal key & root token stay inside the local `openbao_data` volume — never committed to Git or printed in default `./up.sh` output)*.
     2. Enables the KV v2 secrets engine (`secret/`), writes least-privilege HCL ACL policies (`postgres-policy`, `identity-policy`, `smiths-policy`, `materials-policy`), enables AppRole authentication, and creates per-service AppRoles.
     3. Idempotently seeds missing secrets under `secret/data/forge/{postgres,identity,smiths,materials}`:
        - **Auto-generated strong random secrets:** PostgreSQL admin password (`postgres_password`), per-service DB passwords (`identity_db_password`, `smiths_db_password`, `materials_db_password`), and an Ed25519 PKCS#8 PEM `jwt_signing_private_key` *(persisted across restarts in `openbao_data`)*.
        - **Ergonomic local human login:** `bootstrap_steward_password` seeded from `BOOTSTRAP_STEWARD_PASSWORD` (default `mithril-steward-secret`) so local browser sign-in remains predictable unless overridden in `.env`.
     4. Invokes `bao agent` (`exit_after_auth = true`) per service using each service's scoped AppRole credentials to render secret files into isolated `tmpfs` volumes, then exits cleanly.
   - Keep the OpenBao server running (~35 MB RAM idle) so individual services can be restarted, secrets can be inspected via the Web UI (`http://localhost:8200`), and future slices (`commissions`, `treasury`, `procurement`, `lorekeeper`) plug in seamlessly.
   - Provide a small `infra/bao-token.sh` helper to retrieve the local dev root token from `openbao_data` on demand when logging into the OpenBao Web UI.

3. **Defense-in-Depth via Per-Service RAM-Backed `tmpfs` Volumes:**
   - Provision one dedicated named `tmpfs` volume per service (`secrets_postgres`, `secrets_identity`, `secrets_smiths`, `secrets_materials`), rendered by `openbao-init` and mounted **read-only (`:ro`) at `/run/secrets`** exclusively into its owning container:
     - **`postgres`:** `postgres_password` (via native `POSTGRES_PASSWORD_FILE`), `identity_db_password`, `smiths_db_password`, `materials_db_password` (read by `infra/postgres/init/01-init-schemas.sh`, with fallback to `*_DB_PASSWORD` env vars so `compose.test.yml` remains unchanged).
     - **`identity`:** `db_password`, `jwt_signing_private_key`, `bootstrap_steward_password`.
     - **`smiths`:** `db_password`.
     - **`materials`:** `db_password`.
   - **Rootless Podman UID alignment & `tmpfs` lifecycle:** Because `identity`, `smiths`, and `materials` run with `userns_mode: keep-id:uid=65532,gid=65532` (mapping container UID `65532` to the host UID), `openbao-init` runs as default rootless UID `0` (also mapping to the host UID) so app secret files written with mode `0400` appear owned by `65532:65532` inside each microservice, while `postgres` secret files are `chown 70:70` (`0400`) for `postgres:17-alpine`'s UID `70` init scripts. Because Linux/Podman unmounts a named `tmpfs` volume whenever its active mount count reaches `0`, the long-lived `openbao` container also holds read-only mounts on the four `secrets_*` volumes (`/run/secrets-hold/*:ro`) so rendered secrets survive both `openbao-init`'s exit and individual microservice restarts while preserving strict cross-service isolation (`smiths` and `materials` have no mount access to `identity`'s JWT private key or DB credentials).

4. **Vault-Free Automated Testing & Local Dev Ergonomics:**
   - Unit tests (`make test`, `make coverage`) and ephemeral integration tests (`make test-integration` via `infra/compose.test.yml`) remain **100% OpenBao-free**, supplying test connection strings via environment variables or in-memory fakes.
   - `infra/up.sh --reset` and `infra/down.sh --reset` wipe `rivendell-forge_openbao_data` alongside Postgres/NATS volumes for a clean local reset.

## Consequences

- **Vault-agnostic polyglot services:** Go, Rust, and Swift binaries contain zero Vault SDKs or Vault auth/retry code—only standard `*_FILE` readers that work identically with OpenBao Agent, Podman/Docker Secrets, and Kubernetes Secret/CSI volume mounts.
- **Zero plaintext machine credentials in source or Compose:** All DB passwords and `identity`'s Ed25519 JWT signing key are randomly generated and persisted inside OpenBao, eliminating hardcoded credentials and ephemeral-key restart issues.
- **Fail-fast safety:** Unknown YAML keys, out-of-range settings, missing DB passwords, and missing JWT signing keys fail immediately at startup rather than silently masking misconfiguration.
- **Trade-offs & future upgrades:**
  - Startup adds ~1–2s for `openbao-init` to unseal and render `tmpfs` files.
  - Auto-unsealing from the `openbao_data` volume is strictly for zero-touch local dev; production deployments would use cloud KMS auto-unseal and Kubernetes External Secrets / OpenBao Secrets Store CSI Driver.
  - Because `bao agent` runs one-shot (`exit_after_auth = true`), rotating static KV v2 secrets requires restarting the affected service (or re-running `openbao-init` + restart); continuous sidecar rotation or OpenBao's PostgreSQL Database Secrets Engine (dynamic short-lived DB leases) can be added later without changing service `*_FILE` contracts.
