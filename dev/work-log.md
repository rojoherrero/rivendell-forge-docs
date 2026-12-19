# Work Log — `rivendell-forge-docs`

## 2026-12-18 — Slice 5.1: OpenBao Secrets Vault & Compose YAML Overlays

### Summary of Changes
- **OpenBao server & one-shot bootstrap (`infra/openbao/`):**
  - Added `infra/openbao/config.hcl` using OpenBao 2.x integrated `storage "raft"` (`/openbao/file/data`), Web UI enabled on `127.0.0.1:8200`, and `disable_mlock = true`.
  - Added least-privilege HCL policies (`infra/openbao/policies/{postgres,identity,smiths,materials}.hcl`) and one-shot `bao agent` (`exit_after_auth = true`) rendering configs (`infra/openbao/agent/{postgres,identity,smiths,materials}.hcl`).
  - Added idempotent `infra/openbao/init.sh` that auto-initializes and unseals OpenBao (persisting local dev bootstrap keys in `openbao_data/.bootstrap` without logging secrets/tokens), enables KV v2 (`secret/`) and AppRole auth, seeds strong random DB passwords + an RFC 8410 Ed25519 PKCS#8 PEM JWT signing key + `bootstrap_steward_password`, renders per-service `0400` secret files into isolated RAM-backed `tmpfs` volumes, and aligns ownership (`70:70` for `postgres`, rootless UID `0` → `65532` for `keep-id` services).
- **Compose & Postgres init:**
  - Updated `infra/compose.yml` with `openbao`, `openbao-init`, named RAM-backed `tmpfs` secret volumes (`secrets_{postgres,identity,smiths,materials}` held `:ro` on `openbao` so Podman never unmounts them after `openbao-init` exits or during single-service restarts), `CONFIG_FILE` mounts, and `*_FILE` env vars with zero plaintext DB/steward passwords.
  - Added thin Compose YAML overlays (`infra/config/{identity,smiths,materials}.yaml`).
  - Updated `infra/postgres/init/01-init-schemas.sh` to read `*_DB_PASSWORD_FILE` with fallback to `*_DB_PASSWORD` env vars and safe `psql` `:"ident"` / `:'literal'` variable quoting.
- **Scripts & Docs:**
  - Added `infra/bao-token.sh` to print the dev OpenBao root token on demand.
  - Updated `infra/up.sh`, `infra/down.sh` (`--reset` removes `openbao_data` and `secrets_*` volumes), `infra/.env.example`, `infra/README.md`, and `docs/adr/0011-config-and-secrets-vault.md`.

### Verification
- Syntax-checked all shell scripts (`sh -n` / `bash -n`) and parsed all YAML files.
- Verified clean `--reset` boot of `openbao` → `openbao-init` (exit `0`, zero leaked tokens/secrets in logs) → `postgres` (healthy, all 3 roles/schemas created via `*_FILE`).
- Verified `secrets_{identity,smiths,materials}` permissions (`0400`, `65532:65532` under `keep-id:uid=65532,gid=65532`), cross-service isolation, valid Ed25519 PKCS#8 PEM parsing (`openssl pkey -pubout`), least-privilege AppRole policy enforcement (`smiths` allowed `forge/smiths`, denied `forge/identity`), and PostgreSQL auth for all 3 service users with rendered `db_password` files.
- Verified persistence across `./down.sh` + restart without `--reset` (identical Ed25519 public key and DB auth).
- Verified `infra/compose.test.yml` via `infra/run-with-test-infra.sh` still initializes all 3 Postgres roles/schemas cleanly using env-var fallback.

---

## 2026-12-19 — Investigation: Local Contract Mocking Options (Future Work / Icebox)

- Evaluated local mocking approaches to avoid booting and rebuilding the entire polyglot stack during focused single-service or UI development while preventing mock drift.
- Documented full comparison of **MSW**, **Stoplight Prism** (OpenAPI REST + validation proxy), **Bavix GripMock** (Go gRPC stubs from `.proto`), and **Microcks** (all-in-one OpenAPI/gRPC/AsyncAPI hub + contract testing) in `dev/local-mocking-options.md`.
- Logged as unscheduled future work in `dev/roadmap.md` (Section 3 — Icebox), targeted for revisit around Slice 7 (`commissions` internal gRPC) or Slices 8/11 (UI / microfrontends).

---

## 2026-12-19 — Slice 5 Complete (5.2–5.5): Polyglot YAML Config, OpenBao Secrets & Full-Stack Verification

- Completed externalized YAML configuration (`config/default.yaml` baked at `/etc/forge/default.yaml` + `CONFIG_FILE` overlay → env vars → `*_FILE` secrets) and removed all hardcoded secret fallbacks across all 3 backend microservices:
  - **5.2 `rivendell-forge-identity` (Go):** Modular `internal/config/{schema,loader,env,validate}.go` (100% package coverage, 82.8% whole-repo) + `gopkg.in/yaml.v3` (`KnownFields(true)`).
  - **5.3 `rivendell-forge-smiths` (Rust):** Modular `src/config/{duration,schema,overlay,env,validate,mod}.rs` + `adapter/jwks/{mod,cache}.rs` SRP split (82.32% pure prod line coverage) + `serde_yaml_ng` (`deny_unknown_fields`).
  - **5.4 `rivendell-forge-materials` (Swift 6):** Modular `Sources/MaterialsCore/Config/{ConfigDuration,ConfigSchema,ConfigYAML,ConfigEnv,ConfigValidator,ConfigLoader}.swift` (83.58% whole-repo line coverage) + `Yams` with strict `Node` key-allowlist validation.
- **5.5 Full-Stack Verification:**
  - Verified clean `infra/up.sh --reset` full-stack boot (`openbao`, `openbao-init`, `postgres`, `nats`, `identity`, `smiths`, `materials`, `web`, `gateway`) with zero plaintext passwords in source or Compose.
  - Verified redacted startup config logs across all 3 services, `--healthcheck`, seeded materials (`6`), and E2E requests through Caddy gateway `:8080`.
  - Verified per-service `tmpfs` secret isolation (`0400`, UID `65532`; `smiths` and `materials` see only their own `db_password`).
  - Verified Ed25519 JWT signing key persistence across `infra/up.sh --no-build` restart: identical JWKS public key and pre-restart access token accepted (`200 OK`) across `/v1/auth/me`, `/v1/smiths`, and `/v1/materials`.
  - Verified all 3 `make test-integration` suites pass Vault-free against ephemeral `infra/compose.test.yml`.
- Updated `dev/roadmap.md` (marked Slice 5 complete) and recorded Slice 5 learnings in `docs/retrospectives.md`.
