# Architecture & Incremental Roadmap

> Active working document tracking the agreed architecture, vertical-slice checklist, and next milestones for **The Forge of Rivendell**.

> [!IMPORTANT]
> **Active Slice:** [**Slice 11 — Polyglot Mutation Testing (`cargo-mutants`, `gremlins`, `StrykerJS`)**](#active-slice)
> **Completed:** Slices 0–10 · **Up Next:** Slice 12 (Rewrite `rivendell-forge-materials` in Rust) · Slice 13 (Rewrite `rivendell-forge-identity` in Rust)

## 1. Agreed Initial Architecture (Slices 1–2)

```mermaid
flowchart LR
    Client["Client / Bruno / Future UI"] -->|"REST/JSON"| Identity["Identity Service (Go - Slice 1)"]
    Client -->|"REST/JSON + Bearer JWT"| Smiths["Smiths Service (Rust - Slice 2)"]

    Identity -->|"identity_user"| PG_ID[("Postgres (schema: identity)")]
    Smiths -->|"smiths_user"| PG_SM[("Postgres (schema: smiths)")]

    Smiths -. "Fetch & cache JWKS (/.well-known/jwks.json)" .-> Identity

    Identity -- "Protobuf (Buf): IdentityCreated / RolesUpdated / Deactivated" --> NATS["NATS JetStream"]
    NATS -- "Durable Consumer + processed_events idempotency" --> Smiths
    Smiths -- "Protobuf (Buf): SmithOnboarded / ProfileUpdated / AvailabilityChanged / Deactivated" --> NATS
```

### Summary of Locked Decisions

| Area | Decision | Reference |
| --- | --- | --- |
| **Repo topology** | Polyrepo (`rivendell-forge-docs` + 1 repo per service) | [ADR 0002](../docs/adr/0002-polyrepo-and-contracts.md) |
| **Languages** | **Go and Rust** for backend services — **Rust** for platform/perimeter & high-integrity ledgers (`gateway`, `smiths`, `materials` Slice 12, `identity` Slice 13, `treasury` Slice 17) and **Go** for workflows, orchestration & external integrations (`commissions`, `procurement` Slice 19); Swift **frozen** per ADR 0015 | [ADR 0001](../docs/adr/0001-tech-stack-and-messaging.md), [ADR 0003](../docs/adr/0003-auth-and-workforce-boundary.md), [ADR 0008](../docs/adr/0008-internal-grpc-boundary.md), [ADR 0015](../docs/adr/0015-consolidate-backend-to-go-and-rust.md) |
| **Message broker** | NATS JetStream (non-JVM) | [ADR 0001](../docs/adr/0001-tech-stack-and-messaging.md) |
| **Async contracts** | Protobuf via Buf in `proto/`, local `buf generate` per service | [ADR 0002](../docs/adr/0002-polyrepo-and-contracts.md) |
| **HTTP & Internal RPC** | REST/JSON + OpenAPI (`openapi/`) for external APIs; gRPC + Protobuf (`proto/`) for shallow internal sync RPC (starting with `materials` in Swift) | [ADR 0002](../docs/adr/0002-polyrepo-and-contracts.md), [ADR 0008](../docs/adr/0008-internal-grpc-boundary.md) |
| **Database & Infra** | Shared Compose in `infra/`; single Postgres with 1 schema + 1 DB role per service | [ADR 0004](../docs/adr/0004-local-infra-and-messaging-reliability.md) |
| **AuthN / AuthZ** | Ed25519 Access JWT + JWKS + DB-backed revocable Refresh Tokens + RBAC (`steward`, `master_smith`, `smith`, `patron`) | [ADR 0003](../docs/adr/0003-auth-and-workforce-boundary.md) |
| **Reliability** | JetStream durable acks + `processed_events` idempotency + Transactional Outbox (`outbox_events` + `FOR UPDATE SKIP LOCKED` relay) + `FORGE_DLQ` dead-letter stream (`max_deliver` + poison-pill routing) | [ADR 0004](../docs/adr/0004-local-infra-and-messaging-reliability.md) |
| **Observability** | Structured JSON logs tee'd to daily-rolling local JSONL files (`LOG_DIR` → `infra/logs/<service>-YYYY-MM-DD.log`) enriched with `trace_id`/`span_id`, `/healthz` & `/readyz`, end-to-end `X-Request-Id` / `correlation_id` propagation, and opt-in **OpenTelemetry** OTLP/HTTP distributed traces & structured logs (`--profile observability` / `infra/up.sh --observability` → persistent Grafana `otel-lgtm` Tempo + Loki on `:3000`; silent no-op when `OTEL_EXPORTER_OTLP_ENDPOINT` is unset) | [ADR 0004](../docs/adr/0004-local-infra-and-messaging-reliability.md), [ADR 0012](../docs/adr/0012-opentelemetry-and-distributed-observability.md) |
| **AI workflow** | Spec-driven (`AGENTS.md`, Slice Specs, contracts, ADRs, short post-slice retros) | [AGENTS.md](../AGENTS.md) |
| **Service internals** | Pragmatic Hexagonal (Ports & Adapters) + `UnitOfWork` port (Go closure / Rust `TxScope`) | [ADR 0005](../docs/adr/0005-service-internal-architecture.md) |
| **Go stack & tests** | Stdlib `net/http` + `log/slog`, `pgx/v5` + `sqlc`, embedded `goose`, unit fakes + Compose integration tests (Testcontainers later) | [ADR 0006](../docs/adr/0006-go-service-stack-and-testing.md) |
| **Rust stack & tests** | `tokio` + `axum` + `tracing` (JSON), `sqlx` (runtime + `migrate!`, `rustls`), `async-nats` + `prost` (`buf`), unit fakes + `#[ignore]` integration tests + `clippy -D warnings` | [ADR 0007](../docs/adr/0007-rust-service-stack-and-testing.md) |
| **Swift stack (frozen)** | **Frozen (maintenance-only)** for legacy `rivendell-forge-materials` (`Hummingbird 2` + `grpc-swift-2` + `postgres-nio`) pending Slice 12 rewrite in Rust; no new Swift modules | [ADR 0010](../docs/adr/0010-swift-service-stack-and-testing.md) *(superseded)*, [ADR 0015](../docs/adr/0015-consolidate-backend-to-go-and-rust.md) |
| **Web UI & Gateway** | Unified Rust Edge Gateway & Lean Token-Handler BFF (`rivendell-forge-gateway` `:8080`, 7.61 MB `distroless`, AES-256-GCM `HttpOnly` cookies, Ed25519 JWKS AuthN, stateless CSRF, rate limiting, `/bff/health`) + Microfrontend Staff Console: `rivendell-forge-web` App Shell (`@module-federation/vite` Host + `forge_shell/*` SDK) + React 19/TS remotes (`rivendell-forge-mf-inventory`, `rivendell-forge-mf-workforce`) + legacy Go+WASM `rivendell-forge-mf-commerce` (frozen per ADR 0016, rewritten in React 19/TS in Slice 15), all packaged on rootless Rust `static-web-server:3.0.0-beta.6` (~9.8–17.2 MB) | [ADR 0009](../docs/adr/0009-web-ui-and-gateway-baseline.md), [ADR 0013](../docs/adr/0013-microfrontends-architecture.md), [ADR 0014](../docs/adr/0014-edge-gateway-and-lean-bff.md), [ADR 0016](../docs/adr/0016-standardize-mfes-on-react-retire-wasm-crud.md) |
| **Config & Secrets** | Per-service `config/default.yaml` + `CONFIG_FILE` overlay → env vars → `*_FILE` secrets rendered by **OpenBao** + one-shot `bao agent` (`exit_after_auth`) into isolated per-service `tmpfs` volumes (Slice 5) | [ADR 0011](../docs/adr/0011-config-and-secrets-vault.md) |

---

## 2. Incremental Roadmap (Vertical Slices)

### Slice 0 — Architecture, Contracts & Local Infra *(Complete)*
- [x] Initialize `rivendell-forge-docs`, `docs/vision.md`, and `AGENTS.md`
- [x] Record Accepted ADRs (`0001`–`0004`)
- [x] Write **Slice 1 Spec** (`specs/001-identity-service.md`) — endpoints, token lifecycle, seed steward bootstrap, RBAC rules, emitted events, acceptance criteria
- [x] Set up **Buf & Protobuf contracts** (`proto/buf.yaml`, shared event envelope + `forge/identity/v1/events.proto`)
- [x] Write **Identity OpenAPI spec** (`openapi/identity-v1.yaml`)
- [x] Create **Shared local Compose** (`infra/compose.yml` + Postgres init SQL for `identity` & `smiths` schemas/roles + NATS JetStream)

### Slice 1 — `rivendell-forge-identity` (Go) *(Complete)*
- [x] Scaffold Go service repo with local `buf generate` against `rivendell-forge-docs/proto/`
- [x] Implement Postgres migrations (`identity` schema: users, roles, refresh_tokens)
- [x] Implement Argon2id auth, Ed25519 JWT signing + `/.well-known/jwks.json`, refresh/logout rotation & revocation
- [x] Publish `IdentityCreated`, `IdentityRolesUpdated`, `IdentityDeactivated` events to NATS JetStream
- [x] Automated unit & integration tests + brief AI retrospective in [docs/retrospectives.md](../docs/retrospectives.md)

### Slice 2 — `rivendell-forge-smiths` (Rust) *(Complete)*
- [x] Write **Slice 2 Spec** (`specs/002-smiths-service.md`), `openapi/smiths-v1.yaml`, and `forge/smiths/v1/events.proto`
- [x] Scaffold Rust (`axum` + `sqlx` + `async-nats` + `prost`) repo with `buf generate`
- [x] Implement stateless Ed25519 JWT verification via `identity` JWKS + RBAC extractors
- [x] Implement idempotent JetStream consumer (`processed_events` table in `smiths` schema) for auto-provisioning and deactivating smiths
- [x] Implement Smiths REST API (enrich specialties, forge rank, availability, list/filter available smiths)
- [x] End-to-end verification (Go `identity` → NATS → Rust `smiths`) + brief AI retrospective

### Slice 2.5 — Reliability & Test Hardening *(Complete)*
- [x] Introduce **Transactional Outbox** in `identity` (Go) and `smiths` (Rust) so DB writes and NATS publishes are atomic (`outbox_events` + `FOR UPDATE SKIP LOCKED` background relay + immediate commit wakeup)
- [x] Add dead-letter (`FORGE_DLQ`) & poison-message handling + unit/integration tests on JetStream (`decode_error` & `max_deliver_exceeded`)
- [x] Evaluate migrating integration tests to **Testcontainers** (`testcontainers-go` / `testcontainers-rs` via rootless Podman socket) — deferred in favor of fast Compose integration tests (upgraded to ephemeral `infra/compose.test.yml` in Slice 4.5)

### Slice 3 — Forge UI, Gateway & Materials Service *(Complete)*
- [x] Add API Gateway / reverse proxy (`infra/caddy/Caddyfile` on `:8080`, single origin, zero CORS hacks) + Forge Web UI (`rivendell-forge-web` with OpenAPI codegen, role-aware views, and Dark Elven Twilight Forge UI)
- [x] Standardize end-to-end `X-Request-Id` / `correlation_id` (and `causation_id`) propagation across Gateway → HTTP → structured JSON logs → NATS `EventMetadata`
- [x] Add **Materials** (`rivendell-forge-materials` in Swift 6 with internal gRPC `:9093` per ADR 0008 & ADR 0010, Transactional Outbox → `FORGE_MATERIALS`, Reservation TTL Sweeper, and Materials Vault UI in `rivendell-forge-web`)

### Slice 4 — Refactoring, Code Quality & Unit Test Coverage *(Complete)*
All 4 apps refactored under SOLID/SRP/DIP (≤ 350 LOC ceiling), uniform `make coverage` HTML/LCOV reporting added, and isolated `tmpfs` integration testing wired across all backend services (retrospective in [docs/retrospectives.md](../docs/retrospectives.md)):
- [x] **Slice 4.1 — `rivendell-forge-web` (React/TS):** Add `@vitest/coverage-v8` (`make coverage`), split oversized page components, flatten JSX nesting, and expand unit/component test coverage (4 → 31 tests; 55.61% → 96.65% lines; max file 835 → 338 LOC)
- [x] **Slice 4.2 — `rivendell-forge-materials` (Swift 6):** Add containerized `swift test --enable-code-coverage` + `llvm-cov` (`make coverage`), split `MaterialsService`, `PostgresUnitOfWork`, `OutboxRelay`, HTTP, gRPC & NATS adapters, flatten closures, and expand Swift unit tests (6 → 30 tests; 29.16% → 81.23% whole-repo lines / 99.33% non-DB; max file 836 → 273 LOC)
- [x] **Slice 4.3 — `rivendell-forge-identity` (Go):** Add `go test -race -coverprofile` + `go tool cover -html` (`make coverage`) and `make vet`, enable `sqlc` `Querier` interface, split HTTP handlers, Postgres repos & services, and expand unit tests (30.0% → 80.04% whole-repo statements / 87.61% `internal/`; max file 539 → 252 LOC)
- [x] **Slice 4.4 — `rivendell-forge-smiths` (Rust):** Add `cargo-llvm-cov` (`make coverage`), flatten `consumer.rs`, split `outbox.rs`, rename `uow.rs` → `unit_of_work.rs` + `mapping.rs`, add `SmithUseCases`/`IdentityEventHandler` DIP traits & JWKS refresh-on-`InvalidSignature`, and expand Rust unit tests (20 → 42 tests; 80.44% whole-repo pure prod lines / 97–100% domain+app+HTTP+JWKS; max file 544 → 321 LOC)
- [x] **Slice 4.5 — Ephemeral Integration Test Stack & E2E Smoke:** Add RAM-backed `tmpfs` `infra/compose.test.yml` (`postgres-test` `:5433` + `nats-test` `:4223`/`:8223`) + shared `infra/run-with-test-infra.sh`, wire `make test-integration` across `identity`, `smiths`, and `materials`, verify all 3 suites pass in isolation, and verify full-stack `podman-compose up -d --build` E2E on `http://localhost:8080`

### Slice 5 — Externalized YAML Configuration & OpenBao Secrets Vault *(Complete)*
Completed per [ADR 0011](../docs/adr/0011-config-and-secrets-vault.md) (retrospective in [docs/retrospectives.md](../docs/retrospectives.md)):
- [x] Added **OpenBao** (persistent Raft server + idempotent `openbao-init` + one-shot OpenBao Agent `exit_after_auth = true`) rendering per-service secrets into isolated RAM-backed `tmpfs` volumes (`/run/secrets/*`, `0400`, `UID 65532`), including persistent Ed25519 `jwt_signing_private_key`, DB passwords, and `bootstrap_steward_password`
- [x] Introduced typed per-service **`config/default.yaml`** + `CONFIG_FILE` Compose overlays (`infra/config/<service>.yaml`) → env vars → standard `*_FILE` secrets across `identity` (Go, 82.8% cov), `smiths` (Rust, 82.32% cov), `materials` (Swift 6, 83.58% cov), and Postgres, removing all hardcoded secret fallbacks (fail-fast if missing) while keeping unit & `compose.test.yml` integration suites 100% Vault-free and verifying full-stack E2E + JWT persistence across restarts

### Slice 6 — OpenTelemetry & Distributed Observability *(Complete)*
Completed per [ADR 0012](../docs/adr/0012-opentelemetry-and-distributed-observability.md) & [Spec 006](../specs/006-opentelemetry-observability.md) (retrospective in [docs/retrospectives.md](../docs/retrospectives.md)):
- [x] Added opt-in `--profile observability` (`infra/up.sh --observability`) local persistent **Grafana `otel-lgtm`** stack in `infra/compose.yml` (`lgtm_data:/data`, loopback UI `:3000`, OTLP/gRPC `:4317`, OTLP/HTTP `:4318`) with opt-in Caddy tracing snippets (`tracing.disabled.caddy` / `tracing.enabled.caddy`) and zero overhead or error logs in default no-op mode
- [x] Instrumented **Caddy gateway**, **`identity` (Go, 83.7% cov)**, **`smiths` (Rust, 81.04% cov)**, and **`materials` (Swift 6, 84.81% cov)** with typed `observability:` YAML + `OTEL_*` Layer-3 env overrides, OTLP/HTTP Protobuf traces (`/v1/traces`) + structured logs (`/v1/logs`), W3C `traceparent`/`tracestate` propagation across HTTP, internal gRPC (`:9093`), JWKS outbound calls, Transactional Outbox (`outbox_events` columns), and NATS JetStream (`HPUB` headers + `child-of` consumer spans), plus `trace_id`/`span_id` correlation in local JSONL logs (zero OTel imports in `domain/`/`app/`)
- [x] Verified all 3 Vault-free & LGTM-free `make test-integration` suites sequentially and verified full-stack E2E unified Tempo waterfalls (Gateway → Go → NATS → Rust & Gateway → Swift), correlated Loki OTLP logs, `lgtm_data` restart persistence, and clean no-op default mode (`infra/up.sh --no-build`)

### Slice 7 — Microfrontends Evolution (`rivendell-forge-web`) *(Complete)*
Completed per [ADR 0013](../docs/adr/0013-microfrontends-architecture.md) & [Spec 007](../specs/007-microfrontends.md) (retrospective in [docs/retrospectives.md](../docs/retrospectives.md)):
- [x] Evolved **`rivendell-forge-web`** into a thin, domain-agnostic **App Shell (Host)** powered by **`@module-federation/vite`** (**95.83%** lines, 22/22 tests, max file 258 LOC), exposing `forge_shell/{auth,toast,api,ui,bridge}` with strict React/Router/TanStack Query singletons, `<RemoteErrorBoundary>` + `<RemoteRoute>` retry recovery, and a zero-React **`ForgeShellBridge` + `<ImperativeRemoteMount>`** (`mount(container, bridge) => unmount`, `authorizedFetch` single-flight `401` retry) ready for **Rust + WebAssembly** (Leptos/Yew) remotes starting in Slice 8+
- [x] Extracted existing Staff Console domains into two independent SHA-256 polyrepo remotes synced with `contracts/mfe/{forge-shell-v1.d.ts,twilight-forge-theme.css}` via `make gen-contracts`: **`rivendell-forge-mf-inventory`** (`mf_inventory`, `/mf/inventory/*`, **97.57%** lines, 5/5 tests) and **`rivendell-forge-mf-workforce`** (`mf_workforce`, `/mf/workforce/*`, **96.18%** lines, 11/11 tests)
- [x] Replaced static Caddy containers with rootless Rust **`joseluisq/static-web-server:3.0.0-beta.6`** (~9.8 MB images, ~9.9 MB RAM each, `USER 65532:65532`, `no-cache` on `remoteEntry.js`/`entry.js`, `immutable` on `/assets/**` & `*.wasm`, built-in `/livez`/`/readyz`), kept Caddy `:8080` as the Edge Gateway, and verified live E2E + remote stop/restart failure isolation

### Slice 8 — Commissions Service (`commissions`) *(Complete)*
Completed per [specs/008-commissions-service.md](../specs/008-commissions-service.md) (retrospective in [docs/retrospectives.md](../docs/retrospectives.md)):
- [x] **Slice 8.1 — Contracts, Infra & Backend (`rivendell-forge-commissions`, Go `:8084`):** Froze Wave 0 contracts (`openapi/commissions-v1.yaml`, `proto/forge/commissions/v1/events.proto`, `bruno/commissions-v1/`), wired `infra/` (OpenBao `secrets_commissions`, Postgres `commissions` schema/user, Caddy `/v1/commissions*` & `/health/commissions`, Compose), implemented **`rivendell-forge-commissions`** (**80.1%** statements, all hand-written files ≤ 273 LOC, 26.4 MB distroless image, `make test-integration` green), and verified live full-stack E2E + unified 7-span Tempo traces (`gateway → commissions → materials gRPC :9093 → NATS → commissions`), Loki OTLP logs, and default no-op mode
- [x] **Slice 8.2 — Commerce MFE (`rivendell-forge-mf-commerce`, Go + WebAssembly):** Implemented Staff Commissions views (`/commissions`) natively in **Go 1.27 + WebAssembly** (`GOOS=js GOARCH=wasm`, **97.3%** native statement coverage, all files ≤ 305 LOC, **17.2 MB** rootless Rust `static-web-server:3.0.0-beta.6` OCI image, `no-cache` on `/entry.js` + `immutable` content-hashed `.wasm`/`.css`/`wasm_exec.js`), wired `<ImperativeRemoteRoute>` with retry recovery + live **Commissions (Go)** health dot in `rivendell-forge-web` (**95.93%** lines, 23/23 tests), routed `/mf/commerce/*` in `infra/caddy/Caddyfile` & `infra/compose.yml`, and verified live WASM execution + stop/restart failure isolation on `http://localhost:8080`

### Slice 9 — Unified Rust Edge Gateway & Lean BFF (`rivendell-forge-gateway`) *(Complete)*
Completed per [ADR 0014](../docs/adr/0014-edge-gateway-and-lean-bff.md) & [Spec 009](../specs/009-edge-gateway-bff.md) (retrospective in [docs/retrospectives.md](../docs/retrospectives.md)):
- [x] Replaced Caddy at `:8080` with **`rivendell-forge-gateway`** (Rust `axum` + `reqwest`/`rustls` + `aes-gcm` + `jsonwebtoken`, **86.74%** pure prod line coverage, 19/19 tests, max file 286 LOC, **7.58 MB** `distroless` OCI image, **3.2 MB** live RAM): Defense-in-Depth Ed25519 JWKS edge AuthN, stateless AES-256-GCM `HttpOnly` `forge_session` cookies backed by OpenBao `secret/forge/gateway` (`SESSION_KEY_FILE`), single-flight server-side refresh + 15s grace cache, stateless CSRF (`X-Forge-CSRF: 1` + `Origin`/`Sec-Fetch-Site`), per-IP auth rate limiting (`429`), concurrent `GET /bff/health`, streaming `/mf/*` proxy, and pure-Rust OTel OTLP/HTTP root tracing
- [x] Migrated **`rivendell-forge-web`** Host App Shell (**96.67%** lines, 19/19 tests, `AuthContext.tsx` 100%, `Layout.tsx` 99.15%) to `/bff/auth/*`, `/bff/health`, and `X-Forge-CSRF: 1` with zero browser `sessionStorage` tokens and **zero changes** to `mf-inventory`, `mf-workforce`, and `mf-commerce`; removed `infra/caddy/` and verified live full-stack E2E + Grafana Tempo traces + clean default no-op mode

---

### Slice 10 — General Review, Refactoring & Quality Hardening *(Complete)*
Completed across 4 execution waves (report in [dev/slice-10-review.md](slice-10-review.md); retrospective in [docs/retrospectives.md](../docs/retrospectives.md)):
- [x] **Wave 1 — Rust Backends:** Hardened `rivendell-forge-gateway` (**87.7%** lines, 35/35 tests, 7.61 MB OCI) and `rivendell-forge-smiths` (**87.1%** lines, 81/81 unit + 2/2 integration tests, 9.85 MB OCI) — fixing single-flight cancellation/logout grace replay, rate-limiter cap & right-to-left XFF parsing, revoked JWKS fallback + single-flight, `Debug` secret redaction, OTel `CLIENT` span hierarchy, and ADR 0011 parity
- [x] **Wave 2 — Go Backends & Readable Go HTML Coverage:** Built zero-dependency stdlib Go HTML coverage generator (`scripts/go-cover-html/` — `0.0%` delta vs `go tool cover -func`, summary `index.html` + per-file source pages); hardened `rivendell-forge-commissions` (**87.0%** stmts, max 286 LOC, integration & OCI green — H4 shutdown order + `ReadHeaderTimeout`, NATS DLQ `MaxDeliver+3` cushion/`NakWithDelay`/`Drain()`, read-only repo ports + `FOR UPDATE` + `ANY($1::uuid[])` N+1 batching, compensating release `WithoutCancel`, OTel `http.route` cardinality, ADR 0011 parity, JWKS single-flight, sealed `DomainEvent`); applied surgical security patch on on-hold `rivendell-forge-identity` (Argon2id login timing guard + `jwt.WithExpirationRequired()`/nil-claim guards, **83.7%** stmts)
- [x] **Wave 3 — UI/UX Consistency & Frontend/MFE Hardening:** Added `--color-mithril-400`, upgraded `ModalShell` (`size="detail"`, `titleAdornment`, Escape/backdrop dismissal, scroll lock) & retired `DrawerShell` across `contracts/mfe/`, `rivendell-forge-web` (**98.3%** lines, 27/27 tests, max 235 LOC), `rivendell-forge-mf-inventory` (`MaterialDetailModal`, **97.74%** lines, 6/6 tests, max 262 LOC), and `rivendell-forge-mf-workforce` (SRP-split `SmithDetailModal`, **97.48%** lines, 14/14 tests, max 231 LOC); moved service health to top-right `ServiceHealthPill` popover + sticky sidebar; polished editorial Staff Console `/login`; extracted `src/api/bff.ts`; added standalone dev CSRF parity and unmount timer cleanup *(frozen Go+WASM `mf-commerce` intentionally skipped per [ADR 0016](../docs/adr/0016-standardize-mfes-on-react-retire-wasm-crud.md))*
- [x] **Wave 4 — Docs, Infra, Bruno & Live Full-Stack E2E:** Synced `README.md` badges/tree, `AGENTS.md`, `infra/`, `openapi/`, ADR/Spec amendment banners, sibling READMEs, and `bruno/` (rewrote `bruno/README.md`, added `bruno/gateway-v1/`, fixed `bruno/commissions-v1/` fresh-stack smith onboarding); verified live `infra/up.sh --observability --reset` E2E (all 4 services `/bff/health`, BFF cookie/CSRF, full `commissions` lifecycle, 8-span unified Tempo trace with low-cardinality `http.route` & proper `gateway` `CLIENT` span hierarchy, 0 `/healthz`/`/readyz` spans) and clean default no-op restart (`infra/up.sh --no-build`)

---

<a id="active-slice"></a>
### 🔨 Slice 11 — Polyglot Mutation Testing (`cargo-mutants`, `gremlins`, `StrykerJS`) *(Active)*

> [!IMPORTANT]
> **Current focus** — complement the ≥ 85% coverage floor with opt-in `make mutants` targets scoped to high-leverage pure domain rules, state machines, and security-critical adapters before starting the stack-consolidation rewrites (Slices 12–15) and browser E2E suite (Slice 14).
- [ ] Complement the ≥ 85% line-coverage floor with opt-in `make mutants` targets scoped to high-leverage pure domain rules, state machines, and security-critical adapters (excluding `main.*`, `sqlcgen/`, `gen/proto/`, OTel/logging glue, and presentational JSX)
- [ ] **Rust (`rivendell-forge-gateway`, `rivendell-forge-smiths`):** Wire [`cargo-mutants`](https://mutants.rs/) on `src/domain/`, `src/app/`, and security adapters (`ratelimit`, `jwks`), fix surviving mutants, and document diff-only usage (`--in-diff`)
- [ ] **Go (`rivendell-forge-identity`, `rivendell-forge-commissions`):** Wire [`gremlins`](https://github.com/go-gremlins/gremlins) on `internal/domain/`, `internal/app/`, and `internal/adapter/crypto/`, and fix surviving mutants *(skip frozen Go+WASM `mf-commerce` pending Slice 15 React rewrite)*
- [ ] **TypeScript / React (`rivendell-forge-web`, `mf-inventory`, `mf-workforce`):** Wire [`StrykerJS`](https://stryker-mutator.io/) (`@stryker-mutator/vitest-runner`) on shared shell/auth/API logic *(future Slice 18 Android adds native JVM **PITest** via `gradle-pitest-plugin`)*

### Slice 12 — Rewrite `rivendell-forge-materials` in Rust (Retire Swift)
- [ ] Rewrite `rivendell-forge-materials` in **Rust** (`axum` + `tonic` + `sqlx` + `async-nats` + `prost` + pure-Rust OTel 0.33, per [ADR 0007](../docs/adr/0007-rust-service-stack-and-testing.md) & [ADR 0015](../docs/adr/0015-consolidate-backend-to-go-and-rust.md)) — keeping scarce-stock ledger invariants in Rust and proving cross-language Go (`commissions`) → Rust (`materials`) internal gRPC `:9093`
- [ ] Preserve 100% wire, schema, config, and observability parity (`openapi/materials-v1.yaml` `:8083`, `proto/forge/materials/v1/{service,events}.proto` `:9093`, Postgres `materials` schema & migrations, `FORGE_MATERIALS` Transactional Outbox, Reservation TTL Sweeper, OpenBao `secrets_materials` + `config/default.yaml`, OTel OTLP/HTTP, `distroless/static` musl OCI image, `make coverage` ≥ 85%, `make mutants`, `make test-integration`) with zero changes to `commissions`, `gateway`, `mf-inventory`, or `web`
- [ ] Verify full-stack E2E (`infra/up.sh --observability`) including Go `commissions` → Rust `materials` gRPC `:9093` traces, remove Swift toolchain/badge references from docs, and update `specs/004-materials-service.md` & `docs/retrospectives.md`

### Slice 13 — Rewrite `rivendell-forge-identity` in Rust (Rust Platform/Infra Plane)
- [ ] Consolidate the platform/infrastructure security perimeter (`gateway`, `identity`, `static-web-server`) on **Rust** (`axum` + `sqlx` + `async-nats` + `prost` + `argon2` + `ed25519-dalek`/`jsonwebtoken` + `zeroize` + pure-Rust OTel 0.33, per [ADR 0007](../docs/adr/0007-rust-service-stack-and-testing.md)) ahead of Slice 16 public self-registration so `POST /v1/auth/register` is built directly on the Rust implementation
- [ ] Rewrite `rivendell-forge-identity` in-place preserving 100% wire, crypto, schema, config, and observability parity (`openapi/identity-v1.yaml` `:8081`, `/.well-known/jwks.json`, Ed25519 JWT signing + Argon2id password verification + revocable refresh-token rotation, Postgres `identity` schema & migrations, `FORGE_IDENTITY` Transactional Outbox, OpenBao `secrets_identity` + `config/default.yaml`, OTel OTLP/HTTP, `distroless/static` musl OCI image, `make coverage` ≥ 85%, `make mutants`, `make test-integration`) with zero breaking changes to `gateway`, `smiths`, `materials`, `commissions`, or `web`
- [ ] Verify full-stack E2E (`infra/up.sh --observability`) including JWT persistence across restarts, `gateway` BFF cookie flows, and `identity` → NATS → `smiths` Tempo waterfalls, and update `specs/001-identity-service.md` & `docs/retrospectives.md`

### Slice 14 — Playwright Browser E2E Suite & Full Frontend Audit / Refactor
- [ ] Add a containerized **Playwright** browser E2E test suite (`mcr.microsoft.com/playwright` runnable via `make test-e2e` against `http://localhost:8080`) covering the full Staff Console experience across desktop & mobile viewports: BFF cookie login/logout, CSRF protection, cross-MFE navigation (`/smiths` ↔ `/materials` ↔ `/commissions` ↔ `/me` ↔ `/admin/identities`), centered detail modals (`MaterialDetailModal`, `SmithDetailModal`, `Create*`, `EditRoles`, `Deactivate`), `ServiceHealthPill` popover, RBAC role guards (`steward`, `smith`, `patron`), remote stop/restart failure recovery, zero console/page errors, and layout/CSS cascade regression assertions (acting as a black-box parity net ahead of Slice 15 `mf-commerce` React rewrite and Slice 16 `portal`)
- [ ] Conduct a full browser-driven frontend audit & refactor across `rivendell-forge-web`, `rivendell-forge-mf-inventory`, and `rivendell-forge-mf-workforce` using Playwright findings (visual/responsive layout edge cases, keyboard/focus accessibility, ARIA semantics, error/loading states, and CSS/routing hygiene)

### Slice 15 — Rewrite `rivendell-forge-mf-commerce` in React 19 / TypeScript (Retire Go + WASM CRUD)
- [ ] Rewrite **`rivendell-forge-mf-commerce`** in-place from Go + WebAssembly to **React 19 / TypeScript (`@module-federation/vite`)** per [ADR 0016](../docs/adr/0016-standardize-mfes-on-react-retire-wasm-crud.md), preserving 100% Staff Commissions (`/commissions`) functionality using `openapi-typescript`, TanStack Query, `forge_shell/ui` (`ModalShell`, badges), `twilight-forge-theme.css`, `mfe-css-layers.ts`, and rootless Rust `static-web-server` v3 (~9.8 MB image, ≥ 85% Vitest coverage, `make mutants`)
- [ ] Retire the unused zero-React `ForgeShellBridge`, `<ImperativeRemoteMount>`, `<ImperativeRemoteRoute>`, and `forge_shell/bridge` contract from `rivendell-forge-web` and `contracts/mfe/forge-shell-v1.d.ts`, switching `/commissions` to standard `<RemoteRoute>` federated ESM (`/mf/commerce/remoteEntry.js`) *(future WASM reserved strictly for focused compute modules, e.g., PDF/schematic rendering)*
- [ ] Verify live full-stack E2E (`infra/up.sh` + Slice 14 Playwright suite) proving 100% Commissions CRUD/lifecycle parity, failure isolation, and `specs/007-microfrontends.md` / `docs/retrospectives.md` updates

### Slice 16 — Patron Self-Registration, Marketing Landing Page & Customer Portal (`rivendell-forge-portal`)
- [ ] Add public **`POST /v1/auth/register`** endpoint to `rivendell-forge-identity` (strictly assigning the `patron` role only, Argon2id password hashing, issuing Access + Refresh tokens, emitting `IdentityCreated`) and update `openapi/identity-v1.yaml` + `specs/001-identity-service.md`
- [ ] Decide `rivendell-forge-portal` frontend architecture (staying within existing stack languages):
  - **Option A — React 19 + TS + Vite SPA** on rootless Rust `static-web-server` v3 (reuses `twilight-forge-theme.css` + `openapi-typescript`, zero new toolchain, no MFE overhead).
  - **Option B — Go or Rust SSR (`html/template`/`templ` or `askama`) + HTMX** on `distroless` (instant first paint, SEO-friendly storefront, showcases CSR + SSR/HTMX across the platform).
  - **Option C — Astro + TS (with React islands)** on rootless Rust `static-web-server` v3 (zero-JS static marketing landing + interactive React islands for auth/commissions/payments).
- [ ] Create dedicated customer-facing polyrepo **`rivendell-forge-portal`** (decoupled from internal Staff Console `rivendell-forge-web`), taking over the public `/` storefront route on `:8080` (moving Staff Console to `/staff/*` or `/console/*`):
  - **Public Marketing Landing Page:** Attractive Dark Elven Twilight Forge storefront welcoming **Elves, Dwarves, Men (Humans), and Hobbits** — showcasing custom Elven forging (tailored sizing & balance across peoples), **battle-worn weapon & armor restoration / reforging** (repairing blades, shields, and heirlooms damaged fighting goblins, orcs, and trolls), **bulk realm outfitting** for allied realms (**Lothlórien, Mirkwood, Lindon, Mithlond**, and allied kingdoms), **seasonal offers, bundle promotions & volume discounts**, scarce material spotlights, how-commissioning-works walkthrough, and prominent Register / Commission CTAs.
  - **Patron Portal:** Self-registration, sign-in, commission submission supporting **new forging** (with wielder fit/sizing for Elves, Dwarves, Men, and Hobbits), **weapon/armor restoration & reforging** (with condition / battle-damage notes), and **bulk realm commissions** (multi-unit / multi-line batch quantities + allied realm attribution for Lothlórien, Mirkwood, Lindon, Mithlond, and allies), plus live order progress tracking (extending `commissions` OpenAPI/schema as needed for service type, wielder sizing, damage notes, and batch/bulk line items) and Playwright E2E coverage.

### Slice 17 — Treasury / Billing Service (`treasury`)
- [ ] Add **Treasury / Billing** domain service (**Rust** — high-integrity financial ledger per [ADR 0015](../docs/adr/0015-consolidate-backend-to-go-and-rust.md)) to collect money for commissions: pricing/invoices (for individual, restoration, and bulk realm orders), **promotional offers, discount codes & realm volume-tier discounts** (backing the offers/restoration bundles/bulk rates advertised on `rivendell-forge-portal` and manageable by `steward` in Staff Console), deposits & final payments, refunds/voids, payment ledger, NATS integration with `commissions` (e.g. `CommissionQuoted` → `PaymentCollected` / `DepositPaid`), billing views natively inside React `rivendell-forge-mf-commerce`, and patron invoice payment in `rivendell-forge-portal`
- [ ] **Client-side PDF Invoice Generation (Rust + WebAssembly):** Add a focused, zero-UI **Rust + WASM** compute module (per [ADR 0016](../docs/adr/0016-standardize-mfes-on-react-retire-wasm-crud.md)) allowing patrons in `rivendell-forge-portal` (and staff in `rivendell-forge-mf-commerce`) to generate and download formatted Forge PDF invoices directly in the browser with zero backend PDF-rendering load

### Slice 18 — Native Android App (`rivendell-forge-android`)
- [ ] Create dedicated native Android polyrepo **`rivendell-forge-android`** (Kotlin + Jetpack Compose + Material 3 styled with the **Dark Elven Twilight Forge** palette + OpenAPI-aligned HTTP client with Keystore-backed refresh-token rotation against the upgraded Slice 9 `:8080` edge gateway)
- [ ] Implement a **role-aware** mobile experience gated by JWT `roles`: **Patrons** can self-register, submit/track commissions, and pay deposits/invoices; **Smiths** can toggle availability, view assigned commissions, and check Materials Vault stock levels (plus unit, Compose UI, and JVM **PITest** mutation tests)

### Slice 19 — Procurement / Suppliers Service (`procurement`)
- [ ] Add **Procurement** domain service (**Go** — external supplier workflow & integration per [ADR 0015](../docs/adr/0015-consolidate-backend-to-go-and-rust.md)) consuming `forge.materials.v1.low_stock_detected` from NATS JetStream (`FORGE_MATERIALS`) to automatically open deduplicated purchase orders with external providers (e.g., Khazad-dûm, Ered Luin, Lothlórien), track shipment/delivery lifecycle, trigger restocks in `materials` on receipt, and surface provider orders natively via the Inventory/Procurement MFE remote

### Slice 20 — AI Inside the Forge (`lorekeeper`)
- [ ] Add an AI-powered microservice using `pgvector` / LLM integration (schematic search, skill-matching recommendations, or natural-language commission triage)

---

## 3. Icebox (Unscheduled / On the Radar)

Optional future ideas kept here instead of spawning standalone proposal files (may be promoted to a slice later or never tackled). Ordered roughly by priority.

### Automated Code Quality Gates (Zero-Cost Options — Logged 2026-12-15)
- **Constraint:** **$0 / free tooling only**, covering TypeScript/React, Go, Rust, and Swift 6.
- **Existing coverage foundation:** Every repo exposes `make coverage` producing machine-readable profiles (`coverage/lcov.info` for `web`, `materials`, `smiths`; `coverage/coverage.out` for `identity`).
- **Candidate options:**
  - **Option A — Native Local Linters + Free SonarCloud (GitHub Actions CI):** $0 on public repos (free up to 50k LOC private); supports TypeScript, Go, **Swift**, and **Rust** with unified duplication/complexity/security/coverage dashboard and zero local RAM overhead.
  - **Option B — 100% Native Zero-Server Linters + GitHub Actions CI:** $0, no external accounts — `golangci-lint` + `govulncheck` (Go), `cargo clippy -D warnings` + `cargo audit` (Rust), `eslint` + `eslint-plugin-sonarjs` + `tsc --noEmit` (TS), `swift-format lint` (Swift), optional SARIF GitHub Code Scanning.
  - **Option C — Self-Hosted SonarQube Community Build:** $0 local container (`sonarqube:community`), but **Swift is paid-only** and requires ~2–4 GB RAM (JVM + Elasticsearch + Postgres).
- **Open questions if ever pursued:** Public GitHub repos (for free SonarCloud / Code Scanning) vs. strictly local; fast local `make check` vs. CI-only checks; when to turn informational coverage into hard fail thresholds.

### Local Contract Mocking & Lightweight Dev Loops *(Logged 2026-12-19 — Future Work)*
- **Goal:** Avoid building and running all polyglot services during focused single-service or frontend development without introducing mock drift (detailed comparison in [dev/local-mocking-options.md](local-mocking-options.md)).
- **Candidate options:**
  - **Frontend-only dev (Slice 7 MFEs / Slice 15 `portal`):** Opt-in **MSW** (`VITE_MOCK_API=true`) typed with `openapi-typescript` for zero-container UI development.
  - **Single-service backend dev (starting Slice 8 `commissions` → `materials` gRPC `:9093`):** Opt-in `compose.yml` `--profile mock` using **GripMock** (Go, ~15–30 MB, `.proto` + YAML/JSON stubs) + **Prism** (OpenAPI REST mocks + validation proxy), keeping lightweight real `identity` (Go) for Ed25519 JWT/JWKS.
  - **All-in-one CNCF hub alternative:** **Microcks** (`quay.io/microcks/microcks-uber:latest-native`, ~100–200 MB vs ~400 MB–1 GB JVM) for unified OpenAPI + gRPC (+ optional AsyncAPI/NATS) mocking and contract conformance testing.
- **Deferred trigger:** Revisit during heavy UI/MFE iteration in Slices 7/11 or when Slice 8 (`commissions`) introduces cross-service gRPC calls.

### GitHub Projects Board & Issue-Driven Planning via MCP *(Logged 2026-12-20 — Future Work)*
- **Goal:** Complement or replace repo-local `dev/*.md` tracking with a cross-repo **GitHub Projects v2** board (epics, sub-issues, status columns, and slice iterations across `rivendell-forge-*`).
- **Current MCP capability:** The loaded `github` MCP server already supports GitHub Issues & Sub-issues (`issue_write`, `sub_issue_write`, `list_issues`, `search_issues`), but does **not** currently expose Projects v2 (`projects_*`) tools.
- **Candidate approaches when pursued:**
  - **Option A — Enable `projects` toolset on `github-mcp-server`:** Set `GITHUB_TOOLSETS=default,projects` (or `--toolsets=default,projects`) in the MCP server config and grant the PAT `project` scope *(note: user-owned personal Projects v2 require a classic PAT with `project` scope; fine-grained PATs currently only cover org-owned projects)* for full direct board/status/field automation.
  - **Option B — Zero-MCP-change Issues + Auto-Add:** Create a GitHub Project in the web UI with **Workflows → Auto-add to project** enabled for `rivendell-forge-*` repos, and drive parent Slice Epics + Sub-issues through the existing `issue_write` / `sub_issue_write` MCP tools.
- **Hybrid convention to decide:** Keep architectural truth (`docs/adr/`, `specs/`, `proto/`, `openapi/`) in Git, and use GitHub Projects / Issues for live task tracking, wave checklists, and cross-repo progress.
