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

---

## 2026-12-20 — Slice 6 Complete (6.1–6.5): OpenTelemetry & Distributed Observability

### Summary of Changes
- **Architecture & Spec (`docs/adr/`, `specs/`):**
  - Authored and accepted `docs/adr/0012-opentelemetry-and-distributed-observability.md`, updated `docs/adr/0004-local-infra-and-messaging-reliability.md` and `docs/adr/README.md`, and authored & marked implemented `specs/006-opentelemetry-observability.md`.
- **Opt-In Local Observability Stack & Caddy Gateway (`infra/` — Slice 6.1):**
  - Added `otel-lgtm` (`docker.io/grafana/otel-lgtm:latest`, `--profile observability`, persistent `lgtm_data:/data`, loopback `:3000` Grafana UI, `:4317` OTLP/gRPC, `:4318` OTLP/HTTP) to `infra/compose.yml`.
  - Added opt-in Caddy tracing snippets (`infra/caddy/tracing.disabled.caddy` and `infra/caddy/tracing.enabled.caddy` exporting OTLP/HTTP to `http://otel-lgtm:4318` as `rivendell-forge-gateway`) and wired `infra/caddy/Caddyfile`, `infra/up.sh --observability`, `infra/down.sh`, `infra/.env.example`, and `infra/README.md`.
- **Polyglot Instrumentation & Verification (Slices 6.2–6.5):**
  - **6.2 `rivendell-forge-identity` (Go):** OTel v1.48.0 OTLP/HTTP traces & logs (`otelslog` + `MultiHandler`), HTTP tracing middleware, outbox migration `00003` + `sqlcgen`, NATS header injection, JSONL `trace_id`/`span_id` (**83.7%** stmts, max file 246 LOC).
  - **6.3 `rivendell-forge-smiths` (Rust):** OTel 0.33 + `tracing-opentelemetry 0.34` + `opentelemetry-appender-tracing` over pure-Rust `reqwest`/`rustls` (zero OpenSSL/`aws-lc-sys`/`tonic`), Axum & JWKS tracing, outbox migration `0003`, JetStream `CONSUMER` `child-of` span, JSONL `trace_id`/`span_id` (**69/69** tests, **81.04%** pure prod lines, max file 299 LOC).
  - **6.4 `rivendell-forge-materials` (Swift 6):** `swift-distributed-tracing 1.8.0` + `swift-otel 1.6.1` OTLP/HTTP traces & logs (`MultiplexLogHandler`), Hummingbird 2 & `grpc-swift-2` `:9093` tracing, JWKS injection, outbox migration `0002`, pure SwiftNIO NATS `HPUB` headers, JSONL `trace_id`/`span_id` (**51/51** tests, **84.81%** lines, max file 268 LOC).
- **Documentation Closeout:**
  - Updated `specs/006-opentelemetry-observability.md`, `dev/roadmap.md`, and `docs/retrospectives.md`.

### Verification
- Validated Caddy configs (`caddy validate` + `caddy adapt`) and audited cross-repo contract conformance (zero OTel/Tracing imports in `domain/`/`app/`).
- Passed all 3 Vault-free & LGTM-free ephemeral `make test-integration` suites sequentially (`identity`, `smiths` 2/2 in `0.64s`, `materials` in `0.431s`).
- Verified full-stack `./up.sh --observability` E2E in Grafana LGTM (`:3000`):
  - **Tempo:** Unified 5-span trace (`rivendell-forge-gateway` → `rivendell-forge-identity` → `rivendell-forge-smiths`) and 4-span trace (`rivendell-forge-gateway` → `rivendell-forge-materials`) with zero `/healthz`/`/readyz` or self-tracing spans.
  - **Loki:** Correlated OTLP logs from all 3 backend services matching both `trace_id`s, plus matching `trace_id`/`span_id` in `infra/logs/{identity,smiths,materials}-2026-12-20.log`.
  - **Persistence:** Restarted via `./up.sh --observability --no-build` and confirmed traces and logs persisted in `lgtm_data`.
- Verified default no-op mode (`./up.sh --no-build`): `otel-lgtm` not running (`:3000` unreachable), all healthchecks & gateway smoke requests green, JSONL logs omit `trace_id`/`span_id`, and zero OTLP errors in gateway or service logs.
