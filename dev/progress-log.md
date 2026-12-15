# Progress Log — The Forge of Rivendell

Chronological log of completed work sessions, milestones, and handoff notes for upcoming slices.

---

## 2026-12-13 — Session 1: Architecture Foundations (Slice 0), Identity (Slice 1) & Smiths (Slice 2)

### Repositories Created & Pushed
- **`rivendell-forge-docs`** — [github.com/rojoherrero/rivendell-forge-docs](https://github.com/rojoherrero/rivendell-forge-docs) (SHA-256 Git repo, local path: `rivendell-project/rivendell-forge-docs`)
- **`rivendell-forge-identity`** — [github.com/rojoherrero/rivendell-forge-identity](https://github.com/rojoherrero/rivendell-forge-identity) (SHA-256 Git repo, HEAD `6c4835b`, local path: `rivendell-project/rivendell-forge-identity`)
- **`rivendell-forge-smiths`** — [github.com/rojoherrero/rivendell-forge-smiths](https://github.com/rojoherrero/rivendell-forge-smiths) (SHA-256 Git repo, HEAD `592e56b`, local path: `rivendell-project/rivendell-forge-smiths`)

### Architectural Decisions Locked (Accepted ADRs)
- [ADR 0001](../docs/adr/0001-tech-stack-and-messaging.md) — Polyglot **Go** + **Rust**, **PostgreSQL**, **NATS JetStream** (non-JVM).
- [ADR 0002](../docs/adr/0002-polyrepo-and-contracts.md) — Polyrepo topology, **Protobuf (Buf v2)** in `proto/` with local `buf generate`, **REST/JSON + OpenAPI** in `openapi/`.
- [ADR 0003](../docs/adr/0003-auth-and-workforce-boundary.md) — Dedicated **Identity** service (Ed25519 JWT/JWKS, Argon2id, revocable refresh tokens, RBAC roles `steward`, `master_smith`, `smith`, `patron`) + event-driven **Smiths** workforce onboarding/deactivation.
- [ADR 0004](../docs/adr/0004-local-infra-and-messaging-reliability.md) — Shared Podman Compose (`postgres:17-alpine` with per-service schema & role + `nats:2-scratch`), slim non-root `scratch`/`distroless` containers, idempotent consumers first + Transactional Outbox in Slice 2.5, lean observability (daily UTC-rolling JSONL logs in `infra/logs/<service>-YYYY-MM-DD.log` via optional `LOG_DIR` + `X-Request-Id` / `correlation_id` JSON logs; Gateway + Web UI in Slice 3; OpenTelemetry deferred until ~2+ more services are added).
- [ADR 0005](../docs/adr/0005-service-internal-architecture.md) — Pragmatic Hexagonal Architecture (Ports & Adapters) + `UnitOfWork` port (closure-based `WithinTx` in Go; scoped `TxScope` handle in Rust).
- [ADR 0006](../docs/adr/0006-go-service-stack-and-testing.md) — Go baseline (`net/http`, `log/slog`, `pgx/v5`, `sqlc`, embedded `goose` migrations), fast in-memory unit tests + `//go:build integration` Compose tests (Testcontainers tracked for Slice 2.5).
- [ADR 0007](../docs/adr/0007-rust-service-stack-and-testing.md) — Rust baseline (`tokio`, `axum`, `tower-http`, `tracing` JSON, `sqlx` runtime queries + embedded `sqlx::migrate!` with `rustls`, `async-nats` + `prost` via `buf generate`, `reqwest` `rustls` for JWKS caching, `thiserror`/`anyhow`, unit fakes + `#[ignore]` integration tests, `rust:alpine` `musl` → `distroless/static-debian12:nonroot`).
- [ADR 0008](../docs/adr/0008-internal-grpc-boundary.md) — Three-protocol boundary: REST/JSON external, NATS JetStream Protobuf default async, gRPC Protobuf (`proto/forge/<domain>/v1/service.proto`) for shallow internal sync RPC (`grpc-go`, `tonic`, `grpc-swift-2`), designating **`materials`** as a planned **Swift** service.

### Deliverables Completed & Verified
- **Contracts & Specs:**
  - [specs/001-identity-service.md](../specs/001-identity-service.md) (Approved)
  - [openapi/identity-v1.yaml](../openapi/identity-v1.yaml) (OpenAPI 3.1)
  - [proto/forge/common/v1/envelope.proto](../proto/forge/common/v1/envelope.proto) & [proto/forge/identity/v1/events.proto](../proto/forge/identity/v1/events.proto) — passed `buf lint` via `docker.io/bufbuild/buf:latest` with zero warnings.
- **Local Infrastructure (`infra/`):**
  - [infra/compose.yml](../infra/compose.yml) with `postgres:17-alpine`, `nats:2-scratch` (JetStream), `identity` (`:8081`), and `smiths` (`:8082`) wired together with healthchecks.
  - [infra/postgres/init/01-init-schemas.sh](../infra/postgres/init/01-init-schemas.sh) — smoke-tested schema & role isolation (`identity_user` and `smiths_user` cannot touch each other's schemas or `public`).
- **Slice 1 — `rivendell-forge-identity` (Go):**
  - Implemented full Hexagonal + `UnitOfWork` service (`cmd/identity`, `internal/domain`, `internal/app`, `internal/adapter/{crypto,http,nats,postgres}`).
  - Generated Protobuf bindings (`buf generate`) and type-safe SQL (`sqlc generate`).
  - Verified `go test -race ./...` (unit tests with in-memory fakes) and `go test -race -tags=integration ./internal/integration/...` (real Postgres migrations, JWT/JWKS, refresh rotation + family reuse revocation, role updates, deactivation, and 4 Protobuf events verified directly from NATS JetStream `FORGE_IDENTITY`).
  - Built multi-stage OCI image `localhost/rivendell-forge-identity:local` on `gcr.io/distroless/static-debian12:nonroot` at **18.1 MB**.
  - Added Mermaid architecture flow diagram and GitHub links in `rivendell-forge-identity/README.md`.
- **Slice 2 — `rivendell-forge-smiths` (Rust, Complete):**
  - Approved [specs/002-smiths-service.md](../specs/002-smiths-service.md), [openapi/smiths-v1.yaml](../openapi/smiths-v1.yaml), [proto/forge/smiths/v1/events.proto](../proto/forge/smiths/v1/events.proto) (`buf lint` clean), and native Bruno collection [bruno/smiths-v1](../bruno/smiths-v1).
  - Implemented full Hexagonal + scoped `UnitOfWork` (`TxScope`) Rust service (`tokio`, `axum`, `sqlx` runtime + embedded `sqlx::migrate!`, `async-nats`, `prost` via `buf generate`, cached Ed25519 JWKS verifier via `reqwest` `rustls` + `jsonwebtoken`).
  - Verified `cargo fmt --check`, `cargo clippy --all-targets -- -D warnings`, `cargo test` (14/14 unit tests in 0.00s), and `cargo test -- --ignored` (0.23s against Postgres + NATS verifying schema isolation, JetStream onboarding/deactivation, `processed_events` deduplication, stateless Ed25519 JWT/RBAC, and 4 `FORGE_SMITHS` Protobuf events).
  - Built multi-stage static `musl` OCI image `localhost/rivendell-forge-smiths:local` on `gcr.io/distroless/static-debian12:nonroot` at **9.03 MB**.
  - Wired `smiths` into [infra/compose.yml](../infra/compose.yml), added `.containerignore` to `rivendell-forge-identity`, clarified `podman-compose up -d --build` as the primary workflow in [bruno/README.md](../bruno/README.md), and verified the complete Go (`identity`) → NATS JetStream → Rust (`smiths`) stack end-to-end via Bruno.
  - Created multi-root VS Code workspace `/home/serohe/repos/rivendell-forge.code-workspace` and recorded the Slice 2 AI retrospective in [dev/retrospectives.md](retrospectives.md).
- **Developer Tooling & Manual Testing:**
  - Standardized on **Bruno** ([bruno/identity-v1](../bruno/identity-v1), [bruno/README.md](../bruno/README.md), usable via desktop app or VS Code extension); manually verified all Identity endpoints end-to-end.
  - Switched local Antigravity GitHub MCP server to Podman (`ghcr.io/github/github-mcp-server` with `--network=host`).
  - Recorded Slice 0/1 AI retrospective in [dev/retrospectives.md](retrospectives.md).

---

## 2026-12-13 — Session 2: Lean Observability (Local Daily Logs) & Slice 2.5 (Reliability & Test Hardening)

### Observability Adjustment & Local Daily Log Rolling
- Deferred OpenTelemetry until ~2+ more services are added ([ADR 0004](../docs/adr/0004-local-infra-and-messaging-reliability.md), [architecture-proposal.md](architecture-proposal.md)).
- Added optional `LOG_DIR` UTC daily-rolling JSONL file writers with zero new dependencies in both `rivendell-forge-identity` (`cmd/identity/daily_log.go`) and `rivendell-forge-smiths` (`src/logging.rs`), tee'd to `stdout` so `podman-compose logs` still works.
- Wired `LOG_DIR=/var/log/forge`, shared `./logs:/var/log/forge:z` bind mounts, and `userns_mode: keep-id:uid=65532,gid=65532` in [infra/compose.yml](../infra/compose.yml) for `distroless:nonroot` compatibility (`postgres` & `nats` persist via Podman `k8s-file` `max-size: 10mb`).

### Slice 2.5 — Reliability & Test Hardening *(Complete)*
- **Transactional Outbox (`rivendell-forge-identity`, Go):**
  - Added embedded goose migration `00002_outbox_events.sql`, `queries/outbox.sql`, and regenerated `sqlcgen` bindings (`make gen-sqlc`).
  - Moved event publishing onto `app.TxRepositories.Events` inside `UnitOfWork.WithinTx`, eliminating the Postgres-to-NATS dual-write window while keeping `domain/` and `app/` Protobuf-free.
  - Added `postgres.OutboxRelay` (`FOR UPDATE SKIP LOCKED`, bounded exponential backoff `1s`–`30s`, immediate commit wakeup channel, graceful shutdown).
  - Verified `go test -race ./...` (including rollback atomicity and relay retry/backoff unit tests) and `go test -race -tags=integration ./internal/integration/...` (`0.30s` against live Postgres + NATS confirming all 4 `outbox_events` published).
- **Transactional Outbox & `FORGE_DLQ` (`rivendell-forge-smiths`, Rust):**
  - Added `migrations/0002_outbox_events.sql`, `SmithTx::enqueue_event`, `PostgresOutboxStore`, and `OutboxRelay` (`FOR UPDATE SKIP LOCKED`, `tokio::sync::Notify` wakeup, bounded exponential backoff, graceful shutdown), removing direct post-commit publishing from `SmithService` and `IdentitySyncService`.
  - Added `FORGE_DLQ` JetStream stream (`forge.dlq.>`) and `NatsDeadLetterPublisher` (`src/adapter/nats/dlq.rs`), hardened `run_identity_consumer` with `max_deliver` (`NATS_MAX_DELIVER`, default `5`) and `nak_delay` (`NATS_NAK_DELAY_MS`, default `2000`), routing both corrupt Protobuf poison pills (`X-DLQ-Reason: decode_error`) and exhausted retries (`X-DLQ-Reason: max_deliver_exceeded`) to `forge.dlq.smiths.<original_subject>`.
  - Verified `cargo fmt --check`, `cargo clippy --all-targets -- -D warnings`, `cargo test` (20/20 unit tests in `0.00s`), and `cargo test -- --ignored --test-threads=1` (2/2 integration tests in `0.67s`: full E2E outbox + poison-pill & `max_deliver` DLQ routing).
- **Testcontainers Evaluation:**
  - Evaluated `testcontainers-go` / `testcontainers-rs` against rootless Podman (`podman.socket` disabled, SELinux Ryuk friction, dependency/compile weight, Swift asymmetry) in [dev/testcontainers-evaluation.md](testcontainers-evaluation.md) — decided to keep fast Compose integration tests for local dev and future CI `services:` containers.
- **Retrospective:** Recorded Slice 2.5 learnings in [dev/retrospectives.md](retrospectives.md).

### Slice 3 (Part 1) — Single-Origin Caddy Gateway & Forge Web UI *(Complete)*
- **ADR & Spec:** Locked [ADR 0009](../docs/adr/0009-web-ui-and-gateway-baseline.md) and [specs/003-gateway-and-web-ui.md](../specs/003-gateway-and-web-ui.md) after `/grill-me` alignment ([dev/slice-3-design.md](slice-3-design.md)).
- **`rivendell-forge-identity` (`GET /v1/identities`):**
  - Added steward-only paginated `GET /v1/identities` (`status`, `role`, `limit`, `offset`) to `openapi/identity-v1.yaml`, `bruno/identity-v1/3-identities/05-list-identities.bru`, `sqlc`, domain/app/HTTP layers, unit tests, and integration tests.
  - Fixed `identity_integration_test.go` cleanup order (`t.Cleanup(pool.Close)` before truncate cleanup so `t.Cleanup` never runs against a closed pool).
- **Caddy Gateway (`infra/caddy/Caddyfile` + `infra/compose.yml`):**
  - Added single-origin Caddy gateway on `http://localhost:8080` injecting `X-Request-Id` when absent and routing `/v1/auth/*`, `/v1/identities*`, `/.well-known/jwks.json`, `/v1/smiths*`, `/health/{identity,smiths}`, and `/*` → `web:80`.
- **`rivendell-forge-web` (New SHA-256 Polyrepo):**
  - Built React 19 + TypeScript + Vite + Tailwind CSS v4 + TanStack Query app in a **Dark Elven Twilight Forge** aesthetic with containerized Node 22 `Makefile` targets (`make install`, `make gen-api`, `make typecheck`, `make lint`, `make test`, `make build`, `make dev`).
  - Generated typed clients directly from `openapi/{identity,smiths}-v1.yaml` via `openapi-typescript` + `openapi-fetch`, with single-flight `401` → `POST /v1/auth/refresh` rotation middleware.
  - Implemented role-aware screens: `/login`, `/smiths` (filterable Forge Roster + profile enrichment & availability drawer), `/me` (My Workbench + one-click availability switcher), `/admin/identities` (Steward Identity Console with onboard/roles/deactivate modals, last-steward `409` feedback, and async roster-sync toast), and live Go/Rust service health indicator.
  - Verified `make typecheck`, `make lint`, `make test` (3/3 Vitest + RTL tests), `make build`, multi-stage `Containerfile` (`node:22-alpine` → `caddy:2-alpine`), and live E2E smoke test on `http://localhost:8080` (including daily JSONL logs in `infra/logs/`).

### Slice 3 (Part 2) — Materials Service (`rivendell-forge-materials`, Swift 6) & Materials Vault UI *(Complete)*
- **Naming, ADR & Contracts:**
  - Renamed bounded context from `treasury` → `materials` across all architecture docs and ADRs for domain clarity (raw forging inventory, no payments).
  - Locked [ADR 0010](../docs/adr/0010-swift-service-stack-and-testing.md) and [specs/004-materials-service.md](../specs/004-materials-service.md) after `/grill-me` alignment ([dev/materials-design.md](materials-design.md)).
  - Authored `proto/forge/materials/v1/{service,events}.proto` (`buf lint` clean), `openapi/materials-v1.yaml`, and `bruno/materials-v1/` (REST + gRPC collection).
  - Updated `infra/postgres/init/01-init-schemas.sh` (`materials` schema + `materials_user`), `infra/caddy/Caddyfile` (`/v1/materials*`, `/health/materials`), `infra/compose.yml`, and `infra/README.md`.
- **`rivendell-forge-materials` (New SHA-256 Polyrepo — Swift 6):**
  - Built Hexagonal Swift 6 service using **Hummingbird 2** (`:8083`), **`grpc-swift-2`** (`:9093`), **`postgres-nio`**, **`swift-service-lifecycle`** (`ServiceGroup`), **`swift-crypto`** (stateless Ed25519 JWKS verification with rate-limited refresh on signature mismatch), and a zero-C-dependency pure **SwiftNIO NATS 2.x** JetStream producer (`HPUB` + `Nats-Msg-Id` + `PubAck` verification).
  - Implemented materialized counters (`available_qty`, `reserved_qty`), append-only `stock_movements` audit ledger, deadlock-safe sorted-UUID `FOR UPDATE` atomic reservations with `reservation_key` idempotency, `OutboxRelay` (`FOR UPDATE SKIP LOCKED` → `FORGE_MATERIALS`), `ReservationSweeper` (optional `expires_at` TTL), `LOG_DIR` daily UTC JSONL logging (`materials-YYYY-MM-DD.log`), and opt-in `SEED_DEFAULT_MATERIALS=true` (6 Middle-earth materials).
  - Verified Swift 6 strict-concurrency unit tests (6/6 in `0.003s`), live Postgres + NATS + Hummingbird + `grpc-swift-2` integration tests (`0.32s`), `cancelWhenGracefulShutdown` `SIGTERM` handling in `OutboxRelay` & `ReservationSweeper`, deterministic integration test teardown, and multi-stage `Containerfile` (`swift:6.3-noble` → `swift:6.3-noble-slim`, UID `65532` non-root).
- **`rivendell-forge-web` (Materials Vault UI):**
  - Regenerated typed OpenAPI clients (`src/api/gen/materials.d.ts`) via `make gen-api`.
  - Added `/materials` (**Materials Vault** catalog, rarity & low-stock indicators, staff reservations tab, create/restock/adjust modals, append-only stock movement ledger drawer) and live **Materials (Swift)** dot in the sidebar service health pill.
  - Verified `make typecheck`, `make lint`, `make test` (4/4 Vitest + RTL tests), `make build`, and full 7-container Compose E2E on `http://localhost:8080` (`postgres`, `nats`, `identity`, `smiths`, `materials`, `web`, `gateway`) including `infra/logs/materials-YYYY-MM-DD.log`.

### 2026-12-14 — Slice 4.1: `rivendell-forge-web` Refactoring & Unit Test Coverage *(Complete)*
- **Coverage Tooling (`make coverage`):** Added `@vitest/coverage-v8@3.2.7` (matched to installed `vitest@3.2.7`), Vitest V8 HTML (`coverage/index.html`) + LCOV (`coverage/lcov.info`) reporters excluding `src/api/gen/**`, `**/*.d.ts`, `src/test/**`, and `**/*.test.{ts,tsx}`, and ignored `coverage/` in `.gitignore`, `.containerignore`, and `eslint.config.js`.
- **Structural Refactor (3-step commit rhythm):**
  - Extracted shared `src/components/{ModalShell,DrawerShell}.tsx` primitives and domain feature modules `src/features/{materials,identities,smiths}/` (cards, filters, tables, modals, drawers) so page components act as thin route orchestrators.
  - Reduced max non-test source file size from **835 LOC** (`MaterialsPage.tsx`) → **338 LOC** (`SmithDetailDrawer.tsx`); all 28 non-test source files are strictly **≤ 350 LOC**.
- **Unit Test Expansion & Metrics:**
  - Expanded unit suite from **4 tests (2 files)** → **31 tests (7 files)** with colocated tests (`src/features/{materials,identities,smiths}/*.test.tsx`, `src/pages/WorkbenchPage.test.tsx`, `src/auth/AuthContext.test.tsx`, expanded `src/api/client.test.ts`).
  - **Whole-repo unit coverage delta:** Statements/Lines **55.61% → 96.65%** (+41.04 pp), Branches **67.82% → 92.23%** (+24.41 pp), Functions **56.60% → 92.07%** (+35.47 pp).
  - **Domain/UI/Auth/Client coverage:** `src/api` **94.80%**, `src/auth` **97.76%**, `src/components` **98.10%**, `src/features/identities` **99.52%**, `src/features/materials` **99.34%**, `src/features/smiths` **96.79%**, `src/pages` **94.81%** (`WorkbenchPage.tsx`: 4.32% → 94.59%).
- **Verification & Docs:** Updated `rivendell-forge-web/AGENTS.md` and `README.md`; verified `make typecheck`, `make lint`, `make coverage`, `make build`, and `make build-image` (`localhost/rivendell-forge-web:local`).

### 2026-12-15 — Slice 4.2: `rivendell-forge-materials` Refactoring & Unit Test Coverage *(Complete)*
- **Coverage Tooling (`make coverage`):** Added containerized `docker.io/library/swift:6.3-noble` `swift test --enable-code-coverage` + `llvm-cov` target with isolated `--scratch-path .build-coverage`, writing `coverage/index.html` and `coverage/lcov.info` while excluding `.build*`, `Tests/`, and `Gen/`. Ignored `coverage/` and `.build-coverage/` in `.gitignore` and `.containerignore` (plus `dev/` in `.containerignore`).
- **Structural Refactor (SOLID / SRP, 100% API & contract preserving):**
  - Split `MaterialsService.swift` (836 LOC) into 6 focused `MaterialsService` files (`MaterialsService`, `MaterialsCatalogService`, `MaterialsStockService`, `MaterialsReservationService`, `MaterialsReservationResolutionService`, `MaterialsSeedService`), `PostgresUnitOfWork.swift` (551 LOC) into 4 files, `OutboxRelay.swift` (256 LOC) into `PostgresOutboxStore` + `OutboxRelay`, `MaterialsHTTPApp.swift` (487 LOC) into `HTTPModels`/`HTTPMiddleware`/`MaterialsRoutes`, `MaterialsGRPCService.swift` (267 LOC) into `GRPCMappers`/`MaterialsGRPCService`, and `NatsJetStreamPublisher.swift` (255 LOC) into `NatsWireProtocol`/`NatsJetStreamPublisher`. Added backwards-compatible `clock` + JWKS fetcher defaults on `JwksTokenVerifier`.
  - Reduced max non-test, non-generated source file from **836 LOC → 273 LOC** (`Domain/Models.swift`; max in `App/` **211 LOC**); all 30 source files are strictly **≤ 350 LOC**.
- **Unit Test Expansion & Metrics:**
  - Replaced monolithic `MaterialsUnitTests.swift` (6 tests) with `Support/` (`TestFakes`, `TestJWT`, loopback `FakeNatsServer`) + 8 focused Swift Testing suites (**30 tests in 0.108s**).
  - **Whole-repo (`MaterialsCore`) unit coverage delta:** Lines **29.16% → 81.23%** (+52.07 pp), Regions **23.27% → 83.94%** (+60.67 pp), Functions **25.15% → 87.22%** (+62.07 pp).
  - **`Domain/` + `App/` + non-DB adapters line coverage:** **99.33%** (`Domain/*` 100%, `App/*` 99.61–100%, `HTTP/*` 98.47–100%, `GRPC/*` 100%, `NATS/*` 96.47–100%, `JWKS` 98.98%, `OutboxRelay` 98.59%, `ReservationSweeper` 100%, `Config` 100%, `DailyJSONLogHandler` 96.21%).
- **Verification & Docs:** Updated `rivendell-forge-materials/{AGENTS.md,README.md,dev/work-log.md}` and logged cross-repo ephemeral test-stack proposal in [dev/ephemeral-test-infra-proposal.md](ephemeral-test-infra-proposal.md); verified `make test`, `make coverage`, and `make build-image` (`rivendell-forge-materials:local`).

### 2026-12-15 — Slice 4.3: `rivendell-forge-identity` Refactoring & Unit Test Coverage *(Complete)*
- **Coverage Tooling & Quality Gates (`Makefile`):** Added native Go `make coverage` (`go test -race -coverpkg=./internal/...,./cmd/...` filtered to exclude `sqlcgen/` and `internal/gen/` while preserving `mode: atomic`, writing `coverage/coverage.out` + `coverage/index.html`) and `make vet` (`go vet ./...`); ignored `coverage/` in `.gitignore` and `.containerignore`.
- **SOLID / SRP & DIP Refactor (100% API & contract preserving):**
  - Enabled `emit_interface: true` in `sqlc.yaml` (`sqlcgen.Querier`), introduced narrow consumer interfaces (`AuthUseCases`, `IdentityUseCases`) in `internal/adapter/http` and `jetStreamMsgPublisher` in `internal/adapter/nats`.
  - Split `handler.go` (539 LOC) → 5 SRP files (`server.go`, `dto.go`, `middleware.go`, `auth_handlers.go`, `identity_handlers.go`), `repositories.go` (380 LOC) + `outbox_relay.go` (269 LOC) → `unit_of_work.go`, `identity_repo.go`, `refresh_token_repo.go`, `outbox_repo.go`, and pure `outbox_relay.go`, `identity_service.go` (343 LOC) → 3 files (`identity_service.go`, `identity_bootstrap.go`, `identity_lifecycle.go`), flattened `auth_service.go`, split `nats/{codec,publisher}.go`, and extracted `cmd/identity/config.go`.
  - Reduced max non-test, non-generated source file from **539 LOC → 252 LOC** (`internal/app/auth_service.go`); all 28 source files are strictly **≤ 350 LOC**.
- **Unit Test Expansion & Metrics:**
  - Split `internal/app/service_test.go` (691 LOC) into `fakes_test.go`, `auth_service_test.go`, `identity_service_test.go` and added unit suites across `domain`, `http`, `crypto`, `nats`, `postgres`, and `cmd/identity`.
  - **Whole-repo (`internal/` + `cmd/`) statement coverage delta:** **30.0% → 80.04%** (+50.04 pp); **`internal/` total:** **87.61%** (`domain` 100%, `crypto` 95.05%, `http` 90.35%, `app` 88.93%, `postgres` 79.46%, `nats` 77.08%, `cmd/identity/config.go` 100%).
- **Verification & Docs:** Updated `rivendell-forge-identity/{AGENTS.md,README.md,dev/work-log.md}`; verified `make vet`, `make test` (`-race`), `make coverage`, `//go:build integration` compilation, and `make build-image` (`localhost/rivendell-forge-identity:local`).

### Next Up — Slice 4 (Remaining Sub-Slices)
Tracked in [dev/slice-4-refactoring-plan.md](slice-4-refactoring-plan.md) — includes a uniform JaCoCo-equivalent **`make coverage`** HTML + LCOV report in every repo:
- **Slice 4.1:** ~~Refactor, add `@vitest/coverage-v8` (`make coverage`), & expand unit tests for **`rivendell-forge-web`** (React/TS)~~ *(Complete)*
- **Slice 4.2:** ~~Refactor, add `swift test --enable-code-coverage` + `llvm-cov` (`make coverage`), & expand unit tests for **`rivendell-forge-materials`** (Swift 6)~~ *(Complete)*
- **Slice 4.3:** ~~Refactor, add `go test -coverprofile` + HTML (`make coverage`), & expand unit tests for **`rivendell-forge-identity`** (Go)~~ *(Complete)*
- **Slice 4.4:** Refactor, add `cargo-llvm-cov` (`make coverage`), & expand unit tests for **`rivendell-forge-smiths`** (Rust)
- **Slice 4.5:** Add independent ephemeral `tmpfs` Postgres (`:5433`) + NATS (`:4223`) test stack (`infra/compose.test.yml`) and wire `make test-integration` across `materials`, `identity`, and `smiths` ([dev/ephemeral-test-infra-proposal.md](ephemeral-test-infra-proposal.md))
- *(Then Slice 5 — Commissions)* Design and build **`commissions`** (invoking `materials` synchronously over internal gRPC `:9093`, coordinating smith assignments via NATS JetStream, and surfacing Commissions in `rivendell-forge-web`).
- *(On the Radar / Icebox — Unscheduled)* Optional zero-cost static analysis / SonarCloud / native linter options captured for reference in [dev/code-quality-gates-proposal.md](code-quality-gates-proposal.md).
