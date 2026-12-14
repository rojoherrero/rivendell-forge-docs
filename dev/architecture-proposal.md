# Architecture & Incremental Roadmap

> Active working document tracking the agreed architecture, vertical-slice checklist, and next milestones for **The Forge of Rivendell**.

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
| **Languages** | **Go, Rust, and Swift** for backend services (`identity` in Go, `smiths` in Rust, `materials` in Swift; future backend services stick to these three) | [ADR 0001](../docs/adr/0001-tech-stack-and-messaging.md), [ADR 0003](../docs/adr/0003-auth-and-workforce-boundary.md), [ADR 0008](../docs/adr/0008-internal-grpc-boundary.md), [ADR 0010](../docs/adr/0010-swift-service-stack-and-testing.md) |
| **Message broker** | NATS JetStream (non-JVM) | [ADR 0001](../docs/adr/0001-tech-stack-and-messaging.md) |
| **Async contracts** | Protobuf via Buf in `proto/`, local `buf generate` per service | [ADR 0002](../docs/adr/0002-polyrepo-and-contracts.md) |
| **HTTP & Internal RPC** | REST/JSON + OpenAPI (`openapi/`) for external APIs; gRPC + Protobuf (`proto/`) for shallow internal sync RPC (starting with `materials` in Swift) | [ADR 0002](../docs/adr/0002-polyrepo-and-contracts.md), [ADR 0008](../docs/adr/0008-internal-grpc-boundary.md) |
| **Database & Infra** | Shared Compose in `infra/`; single Postgres with 1 schema + 1 DB role per service | [ADR 0004](../docs/adr/0004-local-infra-and-messaging-reliability.md) |
| **AuthN / AuthZ** | Ed25519 Access JWT + JWKS + DB-backed revocable Refresh Tokens + RBAC (`steward`, `master_smith`, `smith`, `patron`) | [ADR 0003](../docs/adr/0003-auth-and-workforce-boundary.md) |
| **Reliability** | JetStream durable acks + `processed_events` idempotency + Transactional Outbox (`outbox_events` + `FOR UPDATE SKIP LOCKED` relay) + `FORGE_DLQ` dead-letter stream (`max_deliver` + poison-pill routing) | [ADR 0004](../docs/adr/0004-local-infra-and-messaging-reliability.md) |
| **Observability** | Structured JSON logs tee'd to daily-rolling local JSONL files (`LOG_DIR` → `infra/logs/<service>-YYYY-MM-DD.log`), `/healthz` & `/readyz`, and end-to-end `X-Request-Id` / `correlation_id` propagation; Gateway in Slice 3; OpenTelemetry deferred until ~2+ more services are added (opt-in Compose profile) | [ADR 0004](../docs/adr/0004-local-infra-and-messaging-reliability.md) |
| **AI workflow** | Spec-driven (`AGENTS.md`, Slice Specs, contracts, ADRs, short post-slice retros) | [AGENTS.md](../AGENTS.md) |
| **Service internals** | Pragmatic Hexagonal (Ports & Adapters) + `UnitOfWork` port (Go closure / Rust `TxScope`) | [ADR 0005](../docs/adr/0005-service-internal-architecture.md) |
| **Go stack & tests** | Stdlib `net/http` + `log/slog`, `pgx/v5` + `sqlc`, embedded `goose`, unit fakes + Compose integration tests (Testcontainers later) | [ADR 0006](../docs/adr/0006-go-service-stack-and-testing.md) |
| **Rust stack & tests** | `tokio` + `axum` + `tracing` (JSON), `sqlx` (runtime + `migrate!`, `rustls`), `async-nats` + `prost` (`buf`), unit fakes + `#[ignore]` integration tests + `clippy -D warnings` | [ADR 0007](../docs/adr/0007-rust-service-stack-and-testing.md) |
| **Swift stack & tests** | Swift 6 (`Hummingbird 2` + `grpc-swift-2` + `swift-service-lifecycle`), `postgres-nio` + embedded SQL migrations, `nats.swift` JetStream, `swift-crypto` Ed25519 JWKS, `swift-log` JSON + `LOG_DIR`, unit fakes + gated Compose integration tests | [ADR 0010](../docs/adr/0010-swift-service-stack-and-testing.md) |
| **Web UI & Gateway** | Thin Caddy reverse proxy (`:8080`, `X-Request-Id`, zero custom code) + `rivendell-forge-web` (React 19 + TS + Vite + Tailwind v4 + TanStack Query + `openapi-typescript`/`openapi-fetch`, containerized Node 22) | [ADR 0009](../docs/adr/0009-web-ui-and-gateway-baseline.md) |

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
- [x] Automated unit & integration tests + brief AI retrospective in `dev/retrospectives.md`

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
- [x] Evaluate migrating integration tests to **Testcontainers** (`testcontainers-go` / `testcontainers-rs` via rootless Podman socket) — documented in [dev/testcontainers-evaluation.md](testcontainers-evaluation.md) (deferred in favor of fast Compose integration tests)

### Slice 3 — Forge UI, Gateway & Materials Service *(Complete)*
- [x] Add API Gateway / reverse proxy (`infra/caddy/Caddyfile` on `:8080`, single origin, zero CORS hacks) + Forge Web UI (`rivendell-forge-web` with OpenAPI codegen, role-aware views, and Dark Elven Twilight Forge UI)
- [x] Standardize end-to-end `X-Request-Id` / `correlation_id` (and `causation_id`) propagation across Gateway → HTTP → structured JSON logs → NATS `EventMetadata`
- [x] Add **Materials** (`rivendell-forge-materials` in Swift 6 with internal gRPC `:9093` per ADR 0008 & ADR 0010, Transactional Outbox → `FORGE_MATERIALS`, Reservation TTL Sweeper, and Materials Vault UI in `rivendell-forge-web`)

### Slice 4 — Refactoring, Code Quality & Unit Test Coverage *(In Progress)*
Tracked in [dev/slice-4-refactoring-plan.md](slice-4-refactoring-plan.md) (zero contract/behavior regressions, plus uniform `make coverage` HTML/LCOV JaCoCo-equivalent reporting in every repo):
- [x] **Slice 4.1 — `rivendell-forge-web` (React/TS):** Add `@vitest/coverage-v8` (`make coverage`), split oversized page components, flatten JSX nesting, and expand unit/component test coverage (4 → 31 tests; 55.61% → 96.65% lines; max file 835 → 338 LOC)
- [ ] **Slice 4.2 — `rivendell-forge-materials` (Swift 6):** Add `swift test --enable-code-coverage` + `llvm-cov` (`make coverage`), split `MaterialsService`, `PostgresUnitOfWork`, HTTP & gRPC adapters, flatten closures, and expand Swift unit tests
- [ ] **Slice 4.3 — `rivendell-forge-identity` (Go):** Add `go test -coverprofile` + `go tool cover -html` (`make coverage`), split HTTP handlers & Postgres repositories, flatten service guards, and expand unit tests
- [ ] **Slice 4.4 — `rivendell-forge-smiths` (Rust):** Add `cargo-llvm-cov` (`make coverage`), flatten `consumer.rs`, split `outbox.rs`, tidy services (plus JWKS refresh-on-mismatch), and expand Rust unit tests

### Slice 5 — Commissions Service (`commissions`)
- [ ] Add **Commissions** domain service (Go, Rust, or Swift) calling `materials` synchronously over internal gRPC (`:9093`) for atomic material reservations, coordinating smith assignments via NATS JetStream, and surfacing Commissions in `rivendell-forge-web`

### Slice 6 — Treasury / Billing Service (`treasury`)
- [ ] Add **Treasury / Billing** domain service (Go, Rust, or Swift) to collect money for commissions: pricing/invoices, deposits & final payments, refunds/voids, payment ledger, NATS integration with `commissions` (e.g. `CommissionQuoted` → `PaymentCollected` / `DepositPaid`), and Billing views in `rivendell-forge-web`

### Slice 7 — Procurement / Suppliers Service (`procurement`)
- [ ] Add **Procurement** domain service (Go, Rust, or Swift) consuming `forge.materials.v1.low_stock_detected` from NATS JetStream (`FORGE_MATERIALS`) to automatically open deduplicated purchase orders with external providers (e.g., Khazad-dûm, Ered Luin, Lothlórien), track shipment/delivery lifecycle, trigger restocks in `materials` on receipt, and surface provider orders in `rivendell-forge-web`

### Slice 8 — Refactoring Round 2: Edge Gateway Evolution & Microfrontends *(Planned)*
Tracked in [dev/slice-8-microfrontends-plan.md](slice-8-microfrontends-plan.md):
- [ ] **Edge Gateway Upgrade (`xcaddy` vs. Traefik vs. Envoy — TBD at 8.0):** Upgrade the single-origin `:8080` gateway with rate limiting, caching headers for `/mf/*`, and observability/dashboard features (evaluating custom `xcaddy` Go plugins, Traefik YAML file provider, and Envoy)
- [ ] **Microfrontends (`@module-federation/vite`):** Evolve `rivendell-forge-web` from a modular SPA into a thin App Shell (Host) + independently deployable domain Remotes (preference: independent polyrepos `rivendell-forge-mf-*`) behind `/mf/<remote>/*`, with shared single-flight auth, React Query cache, Twilight Forge tokens, `<RemoteErrorBoundary>` isolation, and standalone per-remote `make coverage`
- [ ] *(Optional Slice 8 candidate)* Second backend refactoring & coverage sweep across Slices 5–7 services (`commissions`, `treasury`, `procurement`)

### Slice 9 — AI Inside the Forge (`lorekeeper`)
- [ ] Add an AI-powered microservice using `pgvector` / LLM integration (schematic search, skill-matching recommendations, or natural-language commission triage)

### Deferred / Optional — Distributed Tracing
- [ ] *(After ~2 more services are added, e.g., `materials` & `commissions`)* Add OpenTelemetry distributed tracing across Go, Rust, Swift, and NATS behind an opt-in `compose.yml` `--profile observability` flag
