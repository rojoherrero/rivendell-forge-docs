# Progress Log — The Forge of Rivendell

Chronological log of completed work sessions, milestones, and handoff notes for upcoming slices.

---

## 2026-12-13 — Session 1: Architecture Foundations (Slice 0) & Identity Service (Slice 1)

### Repositories Created & Pushed
- **`rivendell-forge-docs`** — [github.com/rojoherrero/rivendell-forge-docs](https://github.com/rojoherrero/rivendell-forge-docs) (SHA-256 Git repo, local path: `rivendell-project/rivendell-forge-docs`)
- **`rivendell-forge-identity`** — [github.com/rojoherrero/rivendell-forge-identity](https://github.com/rojoherrero/rivendell-forge-identity) (SHA-256 Git repo, local path: `rivendell-project/rivendell-forge-identity`)
- **`rivendell-forge-smiths`** — [github.com/rojoherrero/rivendell-forge-smiths](https://github.com/rojoherrero/rivendell-forge-smiths) (SHA-256 Git repo, local path: `rivendell-project/rivendell-forge-smiths` — bare-minimum scaffold initialized)

### Architectural Decisions Locked (Accepted ADRs)
- [ADR 0001](../docs/adr/0001-tech-stack-and-messaging.md) — Polyglot **Go** + **Rust**, **PostgreSQL**, **NATS JetStream** (non-JVM).
- [ADR 0002](../docs/adr/0002-polyrepo-and-contracts.md) — Polyrepo topology, **Protobuf (Buf v2)** in `proto/` with local `buf generate`, **REST/JSON + OpenAPI** in `openapi/`.
- [ADR 0003](../docs/adr/0003-auth-and-workforce-boundary.md) — Dedicated **Identity** service (Ed25519 JWT/JWKS, Argon2id, revocable refresh tokens, RBAC roles `steward`, `master_smith`, `smith`, `patron`) + event-driven **Smiths** workforce onboarding/deactivation.
- [ADR 0004](../docs/adr/0004-local-infra-and-messaging-reliability.md) — Shared Podman Compose (`postgres:17-alpine` with per-service schema & role + `nats:2-scratch`), slim non-root `scratch`/`distroless` containers, idempotent consumers first + Transactional Outbox in Slice 2.5, lean observability in Slices 1–2 (Gateway + Web UI + OpenTelemetry deferred to Slice 3).
- [ADR 0005](../docs/adr/0005-service-internal-architecture.md) — Pragmatic Hexagonal Architecture (Ports & Adapters) + `UnitOfWork` port (closure-based `WithinTx` in Go; scoped `TxScope` handle in Rust).
- [ADR 0006](../docs/adr/0006-go-service-stack-and-testing.md) — Go baseline (`net/http`, `log/slog`, `pgx/v5`, `sqlc`, embedded `goose` migrations), fast in-memory unit tests + `//go:build integration` Compose tests (Testcontainers tracked for Slice 2.5).
- [ADR 0007](../docs/adr/0007-rust-service-stack-and-testing.md) — Rust baseline (`tokio`, `axum`, `tower-http`, `tracing` JSON, `sqlx` runtime queries + embedded `sqlx::migrate!` with `rustls`, `async-nats` + `prost` via `buf generate`, `reqwest` `rustls` for JWKS caching, `thiserror`/`anyhow`, unit fakes + `#[ignore]` integration tests, `rust:alpine` `musl` → `distroless/static-debian12:nonroot`).

### Deliverables Completed & Verified
- **Contracts & Specs:**
  - [specs/001-identity-service.md](../specs/001-identity-service.md) (Approved)
  - [openapi/identity-v1.yaml](../openapi/identity-v1.yaml) (OpenAPI 3.1)
  - [proto/forge/common/v1/envelope.proto](../proto/forge/common/v1/envelope.proto) & [proto/forge/identity/v1/events.proto](../proto/forge/identity/v1/events.proto) — passed `buf lint` via `docker.io/bufbuild/buf:latest` with zero warnings.
- **Local Infrastructure (`infra/`):**
  - [infra/compose.yml](../infra/compose.yml) with `postgres:17-alpine`, `nats:2-scratch` (JetStream), and `identity` service entry.
  - [infra/postgres/init/01-init-schemas.sh](../infra/postgres/init/01-init-schemas.sh) — smoke-tested schema & role isolation (`identity_user` and `smiths_user` cannot touch each other's schemas or `public`).
- **Slice 1 — `rivendell-forge-identity` (Go):**
  - Implemented full Hexagonal + `UnitOfWork` service (`cmd/identity`, `internal/domain`, `internal/app`, `internal/adapter/{crypto,http,nats,postgres}`).
  - Generated Protobuf bindings (`buf generate`) and type-safe SQL (`sqlc generate`).
  - Verified `go test -race ./...` (unit tests with in-memory fakes) and `go test -race -tags=integration ./internal/integration/...` (real Postgres migrations, JWT/JWKS, refresh rotation + family reuse revocation, role updates, deactivation, and 4 Protobuf events verified directly from NATS JetStream `FORGE_IDENTITY`).
  - Built multi-stage OCI image `localhost/rivendell-forge-identity:local` on `gcr.io/distroless/static-debian12:nonroot` at **18.1 MB**.
  - Added Mermaid architecture flow diagram and GitHub links in `rivendell-forge-identity/README.md`.
- **Slice 2 Prep — Rust Baseline & `rivendell-forge-smiths` Initialization:**
  - Locked Rust service stack, Hexagonal `TxScope` `UnitOfWork`, testing, lint (`clippy -D warnings` / `rustfmt`), and slim `musl` container standards in [ADR 0007](../docs/adr/0007-rust-service-stack-and-testing.md), updated [docs/adr/README.md](../docs/adr/README.md) and [AGENTS.md](../AGENTS.md).
  - Initialized `rivendell-forge-smiths` locally (`--object-format=sha256`) with bare-minimum scaffold (`README.md`, `AGENTS.md`, `.gitignore`) and pushed initial commit `9f3773a` to GitHub.
- **Developer Tooling & Manual Testing:**
  - Standardized on **Bruno** ([bruno/identity-v1](../bruno/identity-v1), [bruno/README.md](../bruno/README.md), usable via desktop app or VS Code extension); manually verified all Identity endpoints end-to-end.
  - Switched local Antigravity GitHub MCP server to Podman (`ghcr.io/github/github-mcp-server` with `--network=host`).
  - Recorded Slice 0/1 AI retrospective in [dev/retrospectives.md](retrospectives.md).

### Next Up — Slice 2 (`rivendell-forge-smiths` in Rust)
1. Write **Slice 2 Spec** (`specs/002-smiths-service.md`), **OpenAPI** (`openapi/smiths-v1.yaml`), **Protobuf events** (`proto/forge/smiths/v1/events.proto`), and **Bruno collection** (`bruno/smiths-v1`).
2. Scaffold and implement the Rust service in `rivendell-forge-smiths` per ADR 0005 & ADR 0007 (`tokio`, `axum`, `sqlx` on `smiths` schema, `async-nats` durable JetStream consumer + `processed_events` idempotency, `prost`, stateless Ed25519 JWKS auth middleware, `UnitOfWork` `TxScope`, slim `musl` + `rustls` container).
3. Wire `smiths` into `infra/compose.yml`, verify end-to-end Go (`identity`) → NATS JetStream (Protobuf) → Rust (`smiths`) onboarding & deactivation flow, and record a Slice 2 retrospective in [dev/retrospectives.md](retrospectives.md).
