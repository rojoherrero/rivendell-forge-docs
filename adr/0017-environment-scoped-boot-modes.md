# ADR 0017: Environment-Scoped Boot Modes and Selective Local Development

- **Status:** Accepted
- **Date:** 2026-12-29
- **Extends:** [ADR 0011](0011-config-and-secrets-vault.md) *(vault-agnostic `*_FILE` / env-var secret loading remains unchanged across all backend services)*

## Context

[ADR 0011](0011-config-and-secrets-vault.md) eliminated hardcoded secrets from source code and introduced OpenBao + one-shot `bao agent` rendering into isolated per-service `tmpfs` `/run/secrets` volumes. While this models a production-grade secrets architecture cleanly, coupling every local `infra/up.sh` boot unconditionally to OpenBao introduces unnecessary friction for day-to-day development:

- **Heavier local boot:** Starting the local stack always launches `openbao`, runs `openbao-init`, and wires 6 `tmpfs` volumes even when developing a single service or UI flow.
- **Clunky local database & host-dev ergonomics:** Because OpenBao generates random database passwords, connecting with `psql`/DBeaver or running a service natively on the host (`go run` / `cargo run`) requires retrieving a root token (`./bao-token.sh`) and executing `bao kv get` per service.
- **No selective local boot workflow:** Developers working on one backend microservice still had to reason about the full Compose dependency chain rather than booting backing infra (`--deps-only`) or a focused service slice alongside `make run-local`.

Crucially, every backend service (`identity`, `smiths`, `materials`, `commissions`, `gateway`) and `infra/postgres/init/01-init-schemas.sh` **already** support both direct environment-variable secrets and `*_FILE` secret paths while remaining fail-fast with zero hardcoded secrets in application binaries.

## Decision

1. **Keep the Environment Switch Strictly at the Infrastructure / Compose Layer:**
   - Do **not** add hardcoded development passwords or environment branching (`FORGE_ENV`) inside Go, Rust, or Swift application binaries. Every microservice preserves [ADR 0011](0011-config-and-secrets-vault.md)'s fail-fast, vault-agnostic 4-layer config contract.
   - Express boot environments through layered Podman Compose overlays under a single Compose project name (`rivendell-forge`), selected via `infra/up.sh` (defaulting to **`local`**, with **`--prod`** / `--local` primary flags and `--env <local|prod>` as an alias):
     - **`infra/compose.yml`** — pure, secrets-agnostic base stack (`postgres`, `nats`, backend services, MFEs, `gateway`, and opt-in `otel-lgtm` under `--profile observability`).
     - **`infra/compose.local.yml`** *(default)* — lightweight development overlay with **zero OpenBao containers or `tmpfs` secret volumes**. Injects deterministic local database passwords (`forge_admin_dev`, `identity_dev_pass`, `smiths_dev_pass`, `materials_dev_pass`, `commissions_dev_pass`, `mithril-steward-secret`, all overridable via `infra/.env`) and bind-mounts persistent, auto-generated local cryptographic keys (`infra/.local-secrets/`) read-only into `identity` and `gateway`.
     - **`infra/compose.prod.yml`** — production-parity secrets overlay (`./up.sh --prod`) enabling `openbao`, one-shot `openbao-init`, 6 per-service RAM-backed `tmpfs` `/run/secrets` volumes, `*_FILE` env vars, and `depends_on: openbao-init`. Keeps `http://localhost:8080` browser-testable (`cookie_secure: false`, `ssl_mode: disable` via shared `infra/config/*.yaml`).
   - `--observability` (`--profile observability`) composes **orthogonally** with both local and `--prod` modes.

2. **Prevent Postgres Password Drift via Environment-Isolated Volumes:**
   - PostgreSQL only runs `01-init-schemas.sh` when initializing an empty data directory. Sharing one `postgres_data` volume between `local` (deterministic passwords) and `prod` (OpenBao random passwords) would break authentication whenever a developer switches modes.
   - Each environment overlay therefore mounts its own named persistent volumes under the shared `rivendell-forge` project:
     - **`local`:** `postgres_data_local`, `nats_data_local`.
     - **`prod`:** `openbao_data`, `postgres_data_prod`, `nats_data_prod`, plus the 6 ephemeral `secrets_*` `tmpfs` volumes.
   - Switching between `--env local` and `--env prod` tears down running containers cleanly without port collisions (`:5432`, `:4222`, `:8080`) and never corrupts the other environment's database credentials.

3. **Auto-Generated Gitignored Local Cryptographic Keys (`infra/.local-secrets/`):**
   - `identity` requires a valid multiline Ed25519 PKCS#8 PEM (`JWT_SIGNING_PRIVATE_KEY_FILE`) and `gateway` requires a 32-byte AES-256-GCM key (`SESSION_KEY_FILE`). Committing PEM blocks to Git triggers secret scanners, and multiline PEM strings are fragile in `.env` files.
   - On first `--env local` boot (or `--deps-only`), `infra/up.sh` idempotently generates two files inside gitignored `infra/.local-secrets/` with mode `0600`:
     - `jwt_signing_private_key` (RFC 8410 Ed25519 PKCS#8 PEM)
     - `session_key` (32 random bytes, standard base64)
   - Because `identity` and `gateway` run with `userns_mode: keep-id:uid=65532,gid=65532`, host-owned `0600` bind mounts (`:ro,z`) map cleanly to container UID `65532` while keeping browser sessions and JWTs valid across restarts. `--reset` wipes `infra/.local-secrets/` alongside the active environment's volumes.

4. **Centralized Selective Boot + Thin Per-Repo `make run-local` Targets:**
   - Rather than duplicating `compose.dev.yml` (Postgres + NATS + schema init) across 5–8 service repositories, keep one authoritative Compose stack in `rivendell-forge-docs/infra/` and support:
     - `infra/up.sh --deps-only` — boots only `postgres` + `nats` (plus `otel-lgtm` when `--observability` is passed) and ensures `infra/.local-secrets/` exists in `local` mode.
     - Selective service boot (`infra/up.sh --service <name>` or positional service arguments) — boots only the requested service(s) and their Compose `depends_on` graph (e.g., bringing up `identity` for live JWKS alongside `smiths`).
   - Active backend repositories (`identity`, `smiths`, `commissions`, `gateway`, and future Slice 12+ services/rewrites) expose a thin `make run-local` target pre-wired with the deterministic local dev credentials and `../rivendell-forge-docs/infra/.local-secrets/` paths, mirroring the existing `make test-integration` delegation pattern. Frozen Swift `rivendell-forge-materials` is left untouched ahead of its Slice 12 Rust rewrite.

## Consequences

- **Fast, zero-OpenBao local defaults:** `./up.sh` starts cleanly without OpenBao, and `psql`/DBeaver/host debugging use predictable local credentials matching `compose.test.yml`.
- **Zero drift in production-parity testing:** `./up.sh --prod` preserves the full OpenBao AppRole + `tmpfs` `/run/secrets` architecture from ADR 0011 and can be toggled on demand without wiping local development data.
- **Zero application-binary changes:** No Go, Rust, or Swift service code is modified; fail-fast secret enforcement stays identical across environments.
- **Trade-off:** Switching modes switches between two independent Postgres/NATS data volumes (`*_local` vs `*_prod`), so seeded or test domain data created in `local` mode is intentionally separate from `prod` mode.
