# Slice 4 — Refactoring, Code Quality & Unit Test Coverage

> **Status:** Planned (2026-12-13)  
> **Goal:** Pause new service creation to split oversized files/classes/components, flatten deeply nested control-flow and JSX blocks, and substantially increase unit test coverage across all 4 existing applications (`web`, `materials`, `identity`, `smiths`), keeping external contracts (OpenAPI, Protobuf, Postgres schemas) and all unit/integration tests 100% green.

## 1. Guiding Principles

- **Pure structural refactoring:** No wire-contract or database-schema changes; preserve existing tests while adding thorough unit tests for newly extracted helpers, edge cases, and error paths.
- **Early returns & guard clauses:** Replace nested `if`/`else` and deep closure pyramids with flat guard clauses and small, single-responsibility helper functions/methods.
- **Cohesive files (~150–300 LOC max):** Split god-files along domain/feature boundaries (modals/drawers/cards in React, sub-services/repositories/route groups in Swift/Go/Rust).
- **Measurable unit test coverage:** Measure baseline and post-refactor coverage per repo (`vitest --coverage`, `swift test --enable-code-coverage`, `go test -coverprofile`, Rust unit test count & coverage) and target meaningful branch/edge-case coverage across `domain/`, `app/`, HTTP/gRPC adapters, and UI components.
- **Zero-regression gates per repo:** Run full lint/typecheck/unit/integration suites after each repo refactor before moving to the next.

## 2. Hotspot Audit (Excluding Generated Code)

### Slice 4.1 — `rivendell-forge-web` (React + TypeScript — Highest Nesting / File-Size Priority)
| File | Lines | Refactoring Targets |
| --- | ---: | --- |
| `src/pages/MaterialsPage.tsx` | 835 | Extract `src/features/materials/` (`CreateMaterialModal.tsx`, `MaterialDetailDrawer.tsx`, `MaterialCard.tsx`, `ReservationsTable.tsx`, `MaterialFilters.tsx`) and shared `ModalShell`/`DrawerShell` primitives in `src/components/`. |
| `src/pages/IdentitiesPage.tsx` | 698 | Extract `src/features/identities/` (`CreateIdentityModal.tsx`, `EditRolesModal.tsx`, `DeactivateIdentityModal.tsx`, `IdentityTable.tsx`), reusing `ModalShell`. |
| `src/pages/SmithsPage.tsx` | 608 | Extract `src/features/smiths/` (`SmithDetailDrawer.tsx`, `SmithCard.tsx`, `SmithFilters.tsx`), reusing `DrawerShell`. |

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

### Slice 4.4 — `rivendell-forge-smiths` (Rust)
| File | Lines | Refactoring Targets |
| --- | ---: | --- |
| `src/adapter/nats/consumer.rs` | 439 | Extract message-handling stages (`decode_envelope`, `dispatch_event`, `handle_failure_or_dlq`) to eliminate deep `match`/`if` nesting inside the JetStream loop. |
| `src/adapter/postgres/outbox.rs` | 544 | Separate store, relay loop, and tests (`outbox/store.rs`, `outbox/relay.rs`, `outbox/tests.rs` or cleaner submodules). |
| `src/app/identity_sync.rs` | 423 | Flatten event-dispatch branches and split unit tests into a dedicated submodule if helpful. |
| `src/app/smith_service.rs` | 404 | Extract validation/event-builder helpers to flatten mutation methods. |
| `src/adapter/jwks/mod.rs` | 346 | *(Optional bonus from Slice 3 retro)* Add rate-limited JWKS refresh-on-signature-mismatch matching `materials`. |

## 3. JaCoCo-Equivalent Test Coverage Tooling (`make coverage`)

Every repo gets a uniform **`make coverage`** target that excludes generated code (`gen/`, `Gen/`, `sqlcgen/`, `*.pb.swift`, `*.d.ts`), prints a terminal coverage summary, and writes a browsable **HTML report** + **`lcov.info`** into `coverage/` (gitignored + containerignored):

| Sub-Slice / Repo | Coverage Tool (JaCoCo Equivalent) | Artifacts (`coverage/`) | High-Value Test Gaps to Close |
| --- | --- | --- | --- |
| **4.1 `rivendell-forge-web`** | **`@vitest/coverage-v8`** (`vitest run --coverage`, runs inside Node 22 container) | `coverage/index.html`, `coverage/lcov.info` | Extracted modals/drawers (`CreateMaterialModal`, `MaterialDetailDrawer`, `CreateIdentityModal`, `EditRolesModal`, `SmithDetailDrawer`), filter bars, `WorkbenchPage` availability toggle, `AuthContext` token refresh / logout / 401 retry edge cases, `extractApiError` fallbacks. |
| **4.2 `rivendell-forge-materials`** | **`swift test --enable-code-coverage`** + **`llvm-cov`** (`report` + `show --format=html` + `export --format=lcov`; via `llvm-cov` or `swift:6.3-noble` container) | `coverage/index.html`, `coverage/lcov.info` | HTTP router/middleware (`HummingbirdTesting` unit tests with in-memory fakes covering all routes, query filters, invalid UUID/JSON 400s, RBAC 401/403, 404/409 error mapping), gRPC provider & mappers (error status mapping, auth metadata, `GetReservation`), `EventCodec` roundtrips, `OutboxRelay` retry/failure/backoff paths, `ReservationSweeper` loop, `Config.fromEnv` & `PostgresConfigParser`, `seedDefaultMaterialsIfEmpty` idempotency. |
| **4.3 `rivendell-forge-identity`** | Built-in **`go test -race -coverprofile`** + **`go tool cover -html`** (filtering out `sqlcgen/` & `gen/`) | `coverage/index.html`, `coverage/coverage.out` | HTTP handlers (`httptest` with fake services covering login, refresh, logout, `/me`, JWKS, list/create/roles/deactivate identities, error-to-HTTP mapping, `X-Request-Id` middleware), `daily_log` rollover/error handling, `auth_service` expired/revoked refresh & Argon2id verification, `EventMetadata` correlation propagation. |
| **4.4 `rivendell-forge-smiths`** | **`cargo-llvm-cov`** (`llvm-tools-preview`, `--html` + `--lcov`, ignoring generated `src/gen/`) | `coverage/html/index.html`, `coverage/lcov.info` | HTTP Axum handlers (`tower::ServiceExt::oneshot` with fake services covering all routes, query filters, RBAC extractors, error responses), `consumer.rs` extracted decode/dispatch/retry/DLQ stages, `jwks` caching/expiry/signature-mismatch refresh & invalid token cases, `domain` validation rules, `daily_log` rollover. |

## 4. Execution Checklist

- [ ] **Slice 4.1 — `rivendell-forge-web`:** Configure `@vitest/coverage-v8` + `make coverage` (capture baseline); extract shared `ModalShell`/`DrawerShell` + feature modules for `materials`, `identities`, and `smiths`; expand unit/component tests; verify `make typecheck`, `make lint`, `make coverage`, `make build`.
- [ ] **Slice 4.2 — `rivendell-forge-materials` (Swift):** Add `make coverage` (`swift test --enable-code-coverage` + `llvm-cov` HTML/LCOV, capture baseline); split `MaterialsService`, `PostgresUnitOfWork`, `MaterialsHTTPApp`, and `MaterialsGRPCService` + flatten nested closures; expand unit tests; verify `make coverage` and `RUN_INTEGRATION_TESTS=1 swift test`.
- [ ] **Slice 4.3 — `rivendell-forge-identity` (Go):** Add `make coverage` (`go test -race -coverprofile` + HTML report, capture baseline); split `handler.go` and `repositories.go` + flatten `identity_service.go`; expand HTTP handler, auth, and logging unit tests; verify `make coverage` and `-tags=integration`.
- [ ] **Slice 4.4 — `rivendell-forge-smiths` (Rust):** Add `make coverage` (`cargo-llvm-cov` HTML/LCOV, capture baseline); flatten `consumer.rs`, split `outbox.rs`, tidy `identity_sync.rs` & `smith_service.rs` (plus JWKS refresh-on-mismatch); expand HTTP, consumer, JWKS, and domain unit tests; verify `cargo fmt --check`, `cargo clippy --all-targets -- -D warnings`, `make coverage`, and ignored integration tests.
- [ ] **Wrap-up:** Record Slice 4.1–4.4 before/after metrics (max file sizes, nesting reductions, unit test counts, and coverage %) in `dev/progress-log.md` and `dev/retrospectives.md`.
