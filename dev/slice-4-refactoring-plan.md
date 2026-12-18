# Slice 4 — Refactoring, Code Quality & Unit Test Coverage

> **Status:** In Progress (4.1–4.4 Complete; 4.5 Remaining — incorporates 2026-12-14 plan review & toolchain guardrails)  
> **Goal:** Pause new service creation to split oversized files/classes/components, flatten deeply nested control-flow and JSX blocks, and raise unit test coverage across all 4 existing applications (`web`, `materials`, `identity`, `smiths`), keeping external contracts (OpenAPI, Protobuf, Postgres schemas) and all unit/integration/container checks 100% green.

## 1. Locked Targets & Guiding Principles

- **Contract-preserving scope:** Zero wire-contract (OpenAPI/Protobuf) or database-schema changes. Structural refactoring + test expansion only, with **one agreed behavioral hardening exception**: promoting `smiths` rate-limited JWKS refresh-on-signature-mismatch (Slice 4.4) to required so `smiths` matches `materials`.
- **Early returns & guard clauses:** Replace nested `if`/`else` and deep closure pyramids with flat guard clauses and small, single-responsibility helper functions/methods.
- **File-size guardrail:** Aim for **~150–300 LOC** per cohesive file, with a **hard ceiling of 350 LOC** for non-test, non-generated source files. Split god-files along domain/feature boundaries (modals/drawers/cards in React, sub-services/repositories/route groups in Swift/Go/Rust).
- **Unit test coverage target:**
  - Target **≥ 80% unit coverage** both across `domain/`, `app/`, and non-DB adapters (`http`, `grpc`, `jwks`, `crypto`, `codec`, `web` components/hooks/client) **and** on whole-repo lines/statements (logging before/after deltas).
  - Keep `make coverage` **informational** for now (terminal summary + browsable HTML + machine-readable profile); enforce hard pass/fail thresholds only after baselines settle.
- **3-step commit & safety rhythm per repo:**
  1. Add `make coverage` + `coverage/` ignore rules (`.gitignore` & `.containerignore`) and capture baseline metrics.
  2. Add thin characterization tests for untested entrypoints/adapters, then perform the mechanical structural split (keeping existing unit + integration suites green).
  3. Expand unit tests on the extracted modules to meet coverage targets and update the repo's `AGENTS.md` with the new module layout and `make coverage`.
- **Zero-regression gates:** Run full lint/typecheck/unit/integration suites after each repo refactor before moving to the next, plus container build & `podman-compose up -d --build` E2E verification.

## 2. Hotspot Audit & Refactoring Targets (Excluding Generated Code)

### Slice 4.1 — `rivendell-forge-web` (React + TypeScript — Highest Nesting / File-Size Priority)
| File | Lines | Refactoring Targets |
| --- | ---: | --- |
| `src/pages/MaterialsPage.tsx` | 835 | Extract `src/features/materials/` (`CreateMaterialModal.tsx`, `MaterialDetailDrawer.tsx`, `MaterialCard.tsx`, `ReservationsTable.tsx`, `MaterialFilters.tsx`) and shared `ModalShell`/`DrawerShell` primitives in `src/components/`. |
| `src/pages/IdentitiesPage.tsx` | 698 | Extract `src/features/identities/` (`CreateIdentityModal.tsx`, `EditRolesModal.tsx`, `DeactivateIdentityModal.tsx`, `IdentityTable.tsx`), reusing `ModalShell`. |
| `src/pages/SmithsPage.tsx` | 608 | Extract `src/features/smiths/` (`SmithDetailDrawer.tsx`, `SmithCard.tsx`, `SmithFilters.tsx`), reusing `DrawerShell`. |
| `src/App.test.tsx` *(tests)* | ~290 | Keep app-level routing/smoke tests here; colocate new feature unit tests under `src/features/<domain>/*.test.tsx` instead of growing `App.test.tsx`. |

### Slice 4.2 — `rivendell-forge-materials` (Swift 6)
| File | Lines | Refactoring Targets |
| --- | ---: | --- |
| `Sources/MaterialsCore/App/MaterialsService.swift` | 836 | Split into cohesive extensions/files by responsibility (`MaterialsCatalogService.swift`, `MaterialsReservationService.swift`, `MaterialsSeedService.swift`) and extract flat helper methods inside `withTransaction` closures to eliminate deep nesting. |
| `Sources/MaterialsCore/Adapter/Postgres/PostgresUnitOfWork.swift` | 551 | Split SQL repositories into separate files (`PostgresMaterialsRepo.swift`, `PostgresReservationsRepo.swift`, `PostgresMovementsRepo.swift`, `PostgresUnitOfWork.swift`) and extract row-decoding mappers. |
| `Sources/MaterialsCore/Adapter/HTTP/MaterialsHTTPApp.swift` | 487 | Separate HTTP DTOs (`HTTPModels.swift`), auth/error middleware (`HTTPMiddleware.swift`), and route handlers (`MaterialsRoutes.swift`) instead of registering deeply nested inline closures in `buildRouter`. |
| `Sources/MaterialsCore/Adapter/GRPC/MaterialsGRPCService.swift` | 267 | Extract Protobuf ↔ Domain mappers into `GRPCMappers.swift` and share an auth/request-id helper to keep RPC handlers concise. |

### Slice 4.3 — `rivendell-forge-identity` (Go)
| File | Lines | Refactoring Targets |
| --- | ---: | --- |
| `internal/adapter/http/handler.go` | 539 | Split into `auth_handlers.go`, `identity_handlers.go`, `dto.go`, and `handler.go` (router + middleware/helpers). |
| `internal/adapter/postgres/repositories.go` | 380 | Split by aggregate (`identity_repo.go`, `refresh_token_repo.go`, `outbox_repo.go`) and flatten row-mapping loops. |
| `internal/app/identity_service.go` | 343 | Extract guard/validation helpers and flatten nested transaction closures. |
| `internal/app/service_test.go` *(tests)* | ~650 | Split into `auth_service_test.go` and `identity_service_test.go` alongside the refactored services. |

### Slice 4.4 — `rivendell-forge-smiths` (Rust)
| File | Lines | Refactoring Targets |
| --- | ---: | --- |
| `src/adapter/nats/consumer.rs` | 439 | Extract message-handling stages (`decode_envelope`, `dispatch_event`, `handle_failure_or_dlq`) to eliminate deep `match`/`if` nesting inside the JetStream loop. |
| `src/adapter/postgres/outbox.rs` | 544 | Separate store, relay loop, and tests (`outbox/store.rs`, `outbox/relay.rs`, `outbox/tests.rs` or cleaner submodules). |
| `src/app/identity_sync.rs` | 423 | Flatten event-dispatch branches and split unit tests into a dedicated submodule if helpful. |
| `src/app/smith_service.rs` | 404 | Extract validation/event-builder helpers to flatten mutation methods. |
| `src/adapter/jwks/mod.rs` | 346 | **Required hardening (from Slice 3 retro):** Add rate-limited JWKS refresh-on-signature-mismatch matching `materials` (the one agreed behavioral hardening exception in Slice 4). |

## 3. JaCoCo-Equivalent Test Coverage Tooling (`make coverage`)

Every repo gets a uniform, **informational** **`make coverage`** target that excludes generated code (`gen/`, `Gen/`, `sqlcgen/`, `*.pb.swift`, `*.d.ts`, `Tests/`, `.build/`), prints a terminal coverage summary, and writes a browsable HTML report at **`coverage/index.html`** plus a machine-readable profile (**`coverage/lcov.info`** for JS/Swift/Rust; native **`coverage/coverage.out`** for Go). Add `coverage/` to both `.gitignore` and `.containerignore` in every repo.

- **Execution model:** Use host toolchains where already installed (Go, Rust, Swift), with `docker.io/library/swift:6.3-noble` container fallback if Fedora's `llvm-cov` mismatches `swift-lang`, and the existing Node 22 container for `web` (ADR 0009).

| Sub-Slice / Repo | Coverage Tool & Key Flags | Artifacts (`coverage/`) | High-Value Test Gaps to Close (Target ≥ 80% on Domain/App/Non-DB Adapters) |
| --- | --- | --- | --- |
| **4.1 `rivendell-forge-web`** | **`@vitest/coverage-v8`** (version matched to `vitest`; `make install` with `--network=host`; excludes `src/api/gen/`, `*.d.ts`) | `coverage/index.html`, `coverage/lcov.info` | Colocated tests (`src/features/*/*.test.tsx`) for extracted modals/drawers (`CreateMaterialModal`, `MaterialDetailDrawer`, `CreateIdentityModal`, `EditRolesModal`, `DeactivateIdentityModal`, `SmithDetailDrawer`), filter bars, `WorkbenchPage` availability toggle, `AuthContext` token refresh / logout / 401 retry edge cases, `extractApiError` fallbacks. |
| **4.2 `rivendell-forge-materials`** | **`swift test --enable-code-coverage`** + **`llvm-cov`** (`report`, `show --format=html` → `coverage/index.html`, `export --format=lcov`; `--ignore-filename-regex='(\.build/\|Tests/\|/Gen/)'`; `swift:6.3-noble` fallback if host `llvm-cov` mismatches) | `coverage/index.html`, `coverage/lcov.info` | HTTP router/middleware (`HummingbirdTesting` with fakes: all routes, query filters, invalid UUID/JSON 400s, RBAC 401/403, 404/409 mapping), gRPC provider & mappers (error status mapping, auth metadata, `GetReservation`), **`NatsJetStreamPublisher`** (wire-protocol `CONNECT`/`HPUB`/`PubAck` framing & error paths), **`JwksTokenVerifier`** (cache TTL + rate-limited refresh-on-mismatch), `EventCodec` roundtrips, `OutboxRelay` retry/backoff, `ReservationSweeper`, `Config.fromEnv` & `PostgresConfigParser`, `seedDefaultMaterialsIfEmpty` idempotency. |
| **4.3 `rivendell-forge-identity`** | Built-in **`go test -race -coverpkg=./internal/...,./cmd/... -coverprofile`** + **`go tool cover -html`** (filter out `sqlcgen/` & `internal/gen/` while preserving the `mode: atomic` header line) | `coverage/index.html`, `coverage/coverage.out` | HTTP handlers (`httptest` with fake services: login, refresh, logout, `/me`, JWKS, list/create/roles/deactivate identities, error-to-HTTP mapping, `X-Request-Id` middleware), **`internal/adapter/crypto`** (Ed25519 signing/verification/expiry/tampering, JWKS output, Argon2id), `daily_log` rollover/error handling, `auth_service` expired/revoked refresh & token reuse, `EventMetadata` correlation propagation; split `service_test.go`. |
| **4.4 `rivendell-forge-smiths`** | **`cargo-llvm-cov`** (prereq: `rustup component add llvm-tools-preview` + `cargo install cargo-llvm-cov`; `--ignore-filename-regex '(src/gen/\|tests/)'`; normalize HTML output to `coverage/index.html` + `--lcov`) | `coverage/index.html`, `coverage/lcov.info` | HTTP Axum handlers (`tower::ServiceExt::oneshot` with fake services: all routes, query filters, RBAC extractors, error responses), `consumer.rs` extracted decode/dispatch/retry/DLQ stages, `jwks` caching/expiry/signature-mismatch refresh & invalid token cases, `domain` validation rules, `daily_log` rollover. |

## 4. Slice 4.5 — Ephemeral Independent Test Stack (`infra/compose.test.yml`)

> **Status:** Scheduled after Slice 4.4 (`smiths`), before Slice 5 (OpenTelemetry)  
> **Related:** [ADR 0004](../docs/adr/0004-local-infra-and-messaging-reliability.md)

### Problem
Integration tests in `rivendell-forge-identity`, `rivendell-forge-smiths`, and `rivendell-forge-materials` currently target the main development Compose stack (`infra/compose.yml`: Postgres `:5432` with persistent `postgres_data`, NATS `:4222` with persistent `nats_data`):
1. Test cleanup (`TRUNCATE ... CASCADE`) wipes live/seeded development data in the shared dev database.
2. Running `make test-integration` fails whenever the main dev Compose stack is stopped.

### Proposed Solution
Add a lightweight, self-contained **`infra/compose.test.yml`** (Compose project `rivendell-forge-test`) spinning up **RAM-backed (`tmpfs`), volume-free** containers on non-conflicting ports:
- **`postgres-test`** (`postgres:17-alpine`) on **`127.0.0.1:5433`** with `tmpfs: /var/lib/postgresql/data`, mounting `./postgres/init:/docker-entrypoint-initdb.d:ro,Z` so schema/role isolation tests run verbatim.
- **`nats-test`** (`nats:2-scratch`, `-js -sd /tmp/nats`) on **`127.0.0.1:4223`** with `tmpfs: /tmp/nats`.

Wire `make test-integration` across `materials`, `identity`, and `smiths` to:
1. Start `compose.test.yml` and wait for `postgres-test` healthcheck (~2–3s on `tmpfs`),
2. Run integration tests against `localhost:5433` and `nats://localhost:4223`,
3. Always tear down (`podman-compose -f .../compose.test.yml down -v`) via `trap ... EXIT`.

Benefits: zero risk to dev data, identical polyglot parity across Go/Rust/Swift (no Testcontainers SDKs or `podman.socket`/SELinux Ryuk friction), and ~2–3s boot/teardown.

---

## 5. Execution Checklist & Definition of Done

Follow the 3-step rhythm per repo: **(1) `make coverage` + baseline → (2) characterization tests + mechanical refactor → (3) expanded unit tests + `AGENTS.md` update**.

- [x] **Slice 4.1 — `rivendell-forge-web`:**
  - Configure `@vitest/coverage-v8` + `make coverage` (`coverage/index.html`, `coverage/lcov.info`), add `coverage/` to `.gitignore`/`.containerignore`, capture baseline.
  - Extract `ModalShell`/`DrawerShell` + `src/features/{materials,identities,smiths}/` (all non-test source files ≤ 350 LOC).
  - Add colocated feature/auth/client tests hitting ≥ 80% on UI/auth/client code; update repo `AGENTS.md`; verify `make typecheck`, `make lint`, `make coverage`, `make build`.
- [x] **Slice 4.2 — `rivendell-forge-materials` (Swift 6):**
  - Add `make coverage` (`swift test --enable-code-coverage` + `llvm-cov` in `swift:6.3-noble` with `--scratch-path .build-coverage`), ignore `coverage/` & `.build-coverage/`, capture baseline.
  - Add characterization tests, then split `MaterialsService`, `PostgresUnitOfWork`, `OutboxRelay`, `MaterialsHTTPApp`, `MaterialsGRPCService`, and `NatsJetStreamPublisher` + flatten nested closures (all non-test source files ≤ 350 LOC; max 273 LOC).
  - Expand unit tests across 8 focused suites (HTTP, gRPC, `NatsJetStreamPublisher`, `JwksTokenVerifier`, `EventCodec`, `OutboxRelay`, `ReservationSweeper`, config/seeding) to **99.33%** on `Domain/`/`App/`/non-DB adapters (whole repo 29.16% → 81.23% lines); update repo `AGENTS.md`, `README.md`, and `dev/work-log.md`; verify `make test`, `make coverage`, and `make build-image`.
- [x] **Slice 4.3 — `rivendell-forge-identity` (Go):**
  - Add `make coverage` (`go test -race -coverpkg=./internal/...,./cmd/... -coverprofile` + filtered `coverage/index.html` & `coverage/coverage.out`) & `make vet`, ignore `coverage/`, capture baseline (30.0%).
  - Enable `sqlc` `emit_interface: true` (`sqlcgen.Querier`), introduce HTTP/NATS DIP interfaces, split `handler.go`, `repositories.go`, `outbox_relay.go`, `identity_service.go`, `nats/publisher.go`, and `cmd/identity/main.go` (all non-test source files ≤ 350 LOC; max 252 LOC) and split `service_test.go`.
  - Expand `http`, `crypto`, `nats`, `postgres`, `app`, `domain`, and `cmd/identity` unit tests to **80.04%** whole-repo (**87.61%** `internal/`); update repo `AGENTS.md`, `README.md`, and `dev/work-log.md`; verify `make vet`, `make test`, `make coverage`, `//go:build integration` build, and `make build-image`.
- [x] **Slice 4.4 — `rivendell-forge-smiths` (Rust):**
  - Add `make coverage` (`cargo-llvm-cov` → `coverage/index.html` + `coverage/lcov.info`), ignore `coverage/`, capture baseline (20 tests, 58.37% lines incl. inline tests).
  - Add rate-limited JWKS refresh-on-`InvalidSignature` (parity with `materials`), rename `uow.rs` → `unit_of_work.rs` + `mapping.rs`, introduce `SmithUseCases` & `IdentityEventHandler` DIP traits, and split `outbox/`, `consumer/`, `http/dto.rs`, `jwks/`, `identity_sync/`, and `smith_service/` (all non-test source files ≤ 350 LOC; max 321 LOC).
  - Expand unit tests across all modules (20 → 42 tests) to **80.44%** whole-repo pure production lines (**100%** `domain/*`, `config.rs`, `http/*`, `nats/codec.rs`, `postgres/mapping.rs`; **97.79%** `jwks`, **99.14%** `identity_sync`, **97.24%** `smith_service`); update repo `AGENTS.md`, `README.md`, `dev/work-log.md`, and `specs/002-smiths-service.md`; verify `make fmt`, `make lint`, `make test`, `make coverage`, `cargo test --test integration_test --no-run`, and `make build-image`.
- [ ] **Slice 4.5 — Ephemeral Independent Integration Test Stack (Section 4 above):**
  - Add `infra/compose.test.yml` (project `rivendell-forge-test`) with RAM-backed `tmpfs` `postgres:17-alpine` (`127.0.0.1:5433`, reusing `./postgres/init/01-init-schemas.sh`) and `nats:2-scratch` (`127.0.0.1:4223`, `-js -sd /tmp/nats`) so integration tests never depend on or truncate the main dev Compose stack.
  - Wire `make test-integration` across `rivendell-forge-materials` (Swift), `rivendell-forge-identity` (Go), and `rivendell-forge-smiths` (Rust) to spin up `compose.test.yml`, run integration tests against `:5433`/`:4223`, and tear down via `trap ... EXIT`; verify all 3 integration suites pass cleanly in isolation.
- [ ] **Container & E2E Smoke Verification:**
  - Verify `Containerfile` builds across all 4 repos (`coverage/` excluded from build context) and run `podman-compose up -d --build` in `rivendell-forge-docs/infra/` for a live E2E smoke test on `http://localhost:8080`.
- [ ] **Wrap-up & Docs Hygiene (`rivendell-forge-docs`):**
  - Update affected `specs/` (e.g., `smiths` JWKS refresh-on-mismatch in `specs/002-smiths-service.md`), record Slice 4 learnings & metrics in `docs/retrospectives.md`, check off Slice 4 in `dev/roadmap.md`, and remove `dev/slice-4-refactoring-plan.md` once done.
