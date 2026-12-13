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
- [ADR 0008](../docs/adr/0008-internal-grpc-boundary.md) — Three-protocol boundary: REST/JSON external, NATS JetStream Protobuf default async, gRPC Protobuf (`proto/forge/<domain>/v1/service.proto`) for shallow internal sync RPC (`grpc-go`, `tonic`, `grpc-swift-2`), designating **`treasury`** as a planned **Swift** service.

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

### Next Up — Slice 2.5 (Reliability & Test Hardening)
1. Introduce the **Transactional Outbox** (`outbox_events` + background relay with `FOR UPDATE SKIP LOCKED`) in both `rivendell-forge-identity` (Go) and `rivendell-forge-smiths` (Rust) inside their existing `UnitOfWork` ports.
2. Add dead-letter / poison-message handling tests on NATS JetStream.
3. Evaluate migrating integration tests to **Testcontainers** (`testcontainers-go` / `testcontainers-rs` via rootless Podman socket) for self-contained local & CI runs.
4. *(Slice 3+ ahead)* API Gateway + Valkey (rate limiting / revocation denylist) + end-to-end `X-Request-Id` / `correlation_id` log & event propagation (building on local `infra/logs/` files, with OpenTelemetry revisited after ~2 more services are added) + Web UI (TypeScript + Rust/WASM) + next domain services (`commissions`, `treasury` in **Swift** with internal gRPC per ADR 0008).
