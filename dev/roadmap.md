# Architecture & Incremental Roadmap

> Active working document tracking the agreed architecture, vertical-slice checklist, and next milestones for **The Forge of Rivendell**.

> [!IMPORTANT]
> **Active Slice:** [**Slice 10 — General Review, Refactoring & Quality Hardening**](#active-slice)
> **Completed:** Slices 0–9 · **Up Next:** Slice 11 (Rewrite `rivendell-forge-materials` in Rust or Go)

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
| **Languages** | **Go and Rust** for backend services (`identity` & `commissions` in Go; `smiths` & `gateway` in Rust; Swift **frozen** per ADR 0015 — `materials` scheduled for rewrite in Rust or Go) | [ADR 0001](../docs/adr/0001-tech-stack-and-messaging.md), [ADR 0003](../docs/adr/0003-auth-and-workforce-boundary.md), [ADR 0008](../docs/adr/0008-internal-grpc-boundary.md), [ADR 0015](../docs/adr/0015-consolidate-backend-to-go-and-rust.md) |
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
| **Swift stack (frozen)** | **Frozen (maintenance-only)** for legacy `rivendell-forge-materials` (`Hummingbird 2` + `grpc-swift-2` + `postgres-nio`) pending Slice 11 rewrite in Rust or Go; no new Swift modules | [ADR 0010](../docs/adr/0010-swift-service-stack-and-testing.md) *(superseded)*, [ADR 0015](../docs/adr/0015-consolidate-backend-to-go-and-rust.md) |
| **Web UI & Gateway** | Unified Rust Edge Gateway & Lean Token-Handler BFF (`rivendell-forge-gateway` `:8080`, 7.58 MB `distroless`, AES-256-GCM `HttpOnly` cookies, Ed25519 JWKS AuthN, stateless CSRF, rate limiting, `/bff/health`) + Microfrontend Staff Console: `rivendell-forge-web` App Shell (`@module-federation/vite` Host + `forge_shell/*` SDK + zero-React WASM `ForgeShellBridge`) + independent SHA-256 remotes (`rivendell-forge-mf-inventory`, `rivendell-forge-mf-workforce`, and Go+WASM `rivendell-forge-mf-commerce`), all packaged on rootless Rust `static-web-server:3.0.0-beta.6` (~9.8–17.2 MB) | [ADR 0009](../docs/adr/0009-web-ui-and-gateway-baseline.md), [ADR 0013](../docs/adr/0013-microfrontends-architecture.md), [ADR 0014](../docs/adr/0014-edge-gateway-and-lean-bff.md) |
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

<a id="active-slice"></a>
### 🔨 Slice 10 — General Review, Refactoring & Quality Hardening *(Active)*

> [!IMPORTANT]
> **Current focus** — cross-repo quality, UI/UX consistency, Go coverage reporting, and spec/doc cleanup before starting the Slice 11 `materials` rewrite and external-facing Slices 12–16.

- [ ] Cross-repo review & refactoring pass (SOLID/SRP, ≤ 350 LOC ceiling, hexagonal boundaries, security, and dependency hygiene) across backend services (`identity`, `smiths`, `commissions`, upgraded Slice 9 `gateway`; skip deep refactoring of frozen Swift `materials` pending Slice 11), Staff Console Host & MFE remotes (`web`, `mf-inventory`, `mf-workforce`, `mf-commerce`), and shared `infra/` & contracts
- [ ] **UI/UX consistency pass:**
  - Replace side drawers with centered detail modals (starting with **Materials Vault** in `rivendell-forge-mf-inventory` and checking `DrawerShell` usages in `rivendell-forge-web` / `rivendell-forge-mf-workforce` to match the centered two-column modal introduced in `rivendell-forge-mf-commerce`).
  - Reposition the **Forge Services** health status block (`ServiceHealthPill` in `rivendell-forge-web/src/components/Layout.tsx`) so it no longer sits awkwardly in the middle of the Elrond / Staff Console layout (final placement TBD during Slice 10).
- [ ] **Readable Go HTML coverage reports:** Supplement or replace `go tool cover -html` across Go repos (`rivendell-forge-identity`, `rivendell-forge-commissions`, `rivendell-forge-mf-commerce`) with a clean summary-table HTML report (directory/file breakdown + coverage bars, matching Vitest & `llvm-cov` HTML reports) while keeping `coverage/coverage.out` intact for tooling/badges.
- [ ] Unit/integration test coverage (**≥ 85% minimum across all active repos**), observability/config parity, and documentation/spec drift cleanup across Slices 5–9 before starting Slice 11 and external-facing customer/mobile slices (Slices 12–16)

---

### Slice 11 — Rewrite `rivendell-forge-materials` in Rust or Go (Retire Swift)
- [ ] Decide target backend language for `rivendell-forge-materials` per [ADR 0015](../docs/adr/0015-consolidate-backend-to-go-and-rust.md): **Rust** (`axum` + `tonic` + `sqlx` + `async-nats`) vs. **Go** (`net/http` + `grpc-go` + `sqlc` + `nats.go`)
- [ ] Rewrite `rivendell-forge-materials` in-place preserving 100% wire, schema, config, and observability parity (`openapi/materials-v1.yaml` `:8083`, `proto/forge/materials/v1/{service,events}.proto` `:9093`, Postgres `materials` schema & migrations, `FORGE_MATERIALS` Transactional Outbox, Reservation TTL Sweeper, OpenBao `secrets_materials` + `config/default.yaml`, OTel OTLP/HTTP, `distroless/static` OCI image, `make coverage` ≥ 85%, `make test-integration`) with zero changes to `commissions`, `gateway`, `mf-inventory`, or `web`
- [ ] Verify full-stack E2E (`infra/up.sh --observability`) including `commissions` → `materials` gRPC `:9093` traces, remove Swift toolchain/badge references from docs, and update `specs/004-materials-service.md` & `docs/retrospectives.md`

### Slice 12 — Patron Self-Registration & Customer Portal (`rivendell-forge-portal`)
- [ ] Add public **`POST /v1/auth/register`** endpoint to `rivendell-forge-identity` (strictly assigning the `patron` role only, Argon2id password hashing, issuing Access + Refresh tokens, emitting `IdentityCreated`) and update `openapi/identity-v1.yaml` + `specs/001-identity-service.md`
- [ ] Create dedicated customer-facing polyrepo **`rivendell-forge-portal`** (decoupled from internal Staff Console `rivendell-forge-web`), routed through the `:8080` edge gateway, enabling patrons to self-register, sign in, submit commissions, and track order progress

### Slice 13 — Treasury / Billing Service (`treasury`)
- [ ] Add **Treasury / Billing** domain service (Go or Rust) to collect money for commissions: pricing/invoices, deposits & final payments, refunds/voids, payment ledger, NATS integration with `commissions` (e.g. `CommissionQuoted` → `PaymentCollected` / `DepositPaid`), billing views built natively as an MFE remote in the Staff Console, and patron invoice payment in `rivendell-forge-portal`

### Slice 14 — Native Android App (`rivendell-forge-android`)
- [ ] Create dedicated native Android polyrepo **`rivendell-forge-android`** (Kotlin + Jetpack Compose + Material 3 styled with the **Dark Elven Twilight Forge** palette + OpenAPI-aligned HTTP client with Keystore-backed refresh-token rotation against the upgraded Slice 9 `:8080` edge gateway)
- [ ] Implement a **role-aware** mobile experience gated by JWT `roles`: **Patrons** can self-register, submit/track commissions, and pay deposits/invoices; **Smiths** can toggle availability, view assigned commissions, and check Materials Vault stock levels (plus unit & Compose UI tests)

### Slice 15 — Procurement / Suppliers Service (`procurement`)
- [ ] Add **Procurement** domain service (Go or Rust) consuming `forge.materials.v1.low_stock_detected` from NATS JetStream (`FORGE_MATERIALS`) to automatically open deduplicated purchase orders with external providers (e.g., Khazad-dûm, Ered Luin, Lothlórien), track shipment/delivery lifecycle, trigger restocks in `materials` on receipt, and surface provider orders natively via the Inventory/Procurement MFE remote

### Slice 16 — AI Inside the Forge (`lorekeeper`)
- [ ] Add an AI-powered microservice using `pgvector` / LLM integration (schematic search, skill-matching recommendations, or natural-language commission triage)

---

## 3. Icebox (Unscheduled / On the Radar)

Optional future ideas kept here instead of spawning standalone proposal files (may be promoted to a slice later or never tackled).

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
  - **Frontend-only dev (Slice 7 MFEs / Slice 12 `portal`):** Opt-in **MSW** (`VITE_MOCK_API=true`) typed with `openapi-typescript` for zero-container UI development.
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

### Rust Platform / Infra Plane (`identity` Go → Rust) *(Logged 2026-12-25 — Future Idea)*
- **Idea:** Standardize platform/infrastructure-plane services on **Rust** (`gateway`, `static-web-server`, and potentially `identity`) while keeping business-domain services primarily in **Go** (or mixed Go/Rust).
- **Status:** Intentionally unscheduled; revisit after **Slice 11** (`materials` rewrite) and **Slice 12** (`POST /v1/auth/register`) to weigh the cohesion benefit against the cost of a second full rewrite.

### Mutation Testing (Polyglot PITest Equivalents) *(Logged 2026-12-25 — Future Idea)*
- **Goal:** Complement the ≥ 85% line-coverage floor by verifying assertion strength on pure domain rules, state machines, and security-critical adapters.
- **Tooling by stack:**
  - **Rust (`gateway`, `smiths`):** [`cargo-mutants`](https://mutants.rs/) (scoped to `src/domain/`, `src/app/`, and security adapters like `ratelimit`/`jwks`, plus `--in-diff` on PRs).
  - **Go (`identity`, `commissions`, `mf-commerce`):** [`gremlins`](https://github.com/go-gremlins/gremlins) (scoped to `internal/domain/`, `internal/app/`, `internal/adapter/crypto/`, `internal/ui/`, plus `--diff`).
  - **TypeScript / React (`web`, `mf-inventory`, `mf-workforce`):** [`StrykerJS`](https://stryker-mutator.io/) (`@stryker-mutator/vitest-runner`) on shared shell/auth/API logic.
  - **Kotlin / Android (Slice 14 `rivendell-forge-android`):** Native **PITest** (`gradle-pitest-plugin`) on pure JVM domain/ViewModel unit tests.
- **Workflow convention if adopted:** Expose as an opt-in `make mutants` target (separate from fast `make test`) and exclude `main.*`, `sqlcgen/`, `gen/proto/`, OTel/logging glue, and presentational JSX.
