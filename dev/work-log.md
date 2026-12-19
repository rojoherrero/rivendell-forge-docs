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
