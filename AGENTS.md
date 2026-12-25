# AI Engineering Playbook (`AGENTS.md`)

This file defines shared conventions for humans and AI agents working across **The Forge of Rivendell** repositories (`rivendell-forge-docs` and every service repo).

## 1. Source of Truth Hierarchy

Before designing or coding in any service repository, consult `rivendell-forge-docs` in this order:
1. **`docs/adr/`** — Accepted architectural decisions (do not contradict without proposing a superseding ADR).
2. **`docs/vision.md`** — Timeless domain vision: ubiquitous language, RBAC roles, and domain bounded contexts only (keep slice numbers, tech stacks, and platform/refactoring milestones out of `vision.md` — those live in `dev/roadmap.md`).
3. **`proto/`** & **`openapi/`** — Authoritative async event schemas (Protobuf/Buf) and HTTP contracts (OpenAPI).
4. **`specs/`** — **Work done:** living canonical specifications of the implemented system (scope, contracts, edge cases, acceptance criteria). Keep these updated as each slice completes.
5. **`dev/`** — **Work to be done:** single-source-of-truth slice schedule & icebox (`dev/roadmap.md`) plus in-progress and planned slice plans (`dev/slice-*.md`). Once a slice is done, fold its finalized behavior into `specs/` + `docs/adr/`, check it off in `dev/roadmap.md` and move the `#active-slice` highlight (top `[!IMPORTANT]` banner + inline spotlight) to the next slice, remove the finished plan from `dev/`, and record pitfalls/learnings in `docs/retrospectives.md`.

## 2. Spec-Driven Slice Workflow

Every feature or microservice slice follows five steps:

1. **Spec:** Write a concise slice spec in `specs/` (goals, non-goals, HTTP endpoints, NATS events, failure modes, acceptance criteria).
2. **Contracts:** Define or update `.proto` event schemas (linted with `buf lint`) and OpenAPI specs in `rivendell-forge-docs`.
3. **Plan:** Break the implementation into small, reviewable steps inside the target service repo.
4. **Implement & Verify:** Write code alongside unit + integration tests (real Postgres & NATS via Compose where appropriate). Never skip error handling, idempotency checks, or migrations.
5. **Close & Retrospect:** Fold the completed work into `specs/` (work done), check off the slice in `dev/roadmap.md` and advance the `#active-slice` highlight (top `[!IMPORTANT]` banner + inline `🔨 ... *(Active)*` spotlight) to the next slice, remove the finished plan from `dev/` (work to be done), update each modified service repo's `dev/work-log.md`, and record key pitfalls/learnings in `docs/retrospectives.md`.

## 3. Cross-Service Engineering Rules

- **Internal architecture:** Follow Pragmatic Hexagonal Architecture (Ports & Adapters) with a `UnitOfWork` port for atomic multi-repository transactions (see [ADR 0005](docs/adr/0005-service-internal-architecture.md)). Keep `domain/` and `app/` free of HTTP, SQL driver, NATS, and Protobuf imports.
- **Go baseline & testing:** Use stdlib `net/http` + `log/slog`, `pgx/v5` + `sqlc`, embedded `goose` migrations, fast unit tests with hand-written in-memory fakes, and `//go:build integration` tests against `infra/compose.yml` (see [ADR 0006](docs/adr/0006-go-service-stack-and-testing.md)).
- **Rust baseline & testing:** Use `tokio` + `axum` + `tower-http` + `tracing` (JSON), `sqlx` (runtime queries + embedded `sqlx::migrate!`, `rustls`), `async-nats` + `prost` (`buf generate`), `thiserror`, fast `cargo test` unit fakes + `#[ignore]` Compose integration tests, and `cargo clippy --all-targets -- -D warnings` + `cargo fmt --check` (see [ADR 0007](docs/adr/0007-rust-service-stack-and-testing.md)).
- **Swift baseline (frozen — legacy only):** Swift is **frozen** per [ADR 0015](docs/adr/0015-consolidate-backend-to-go-and-rust.md) — do not start new services or modules in Swift. `rivendell-forge-materials` remains maintenance-only under its existing [ADR 0010](docs/adr/0010-swift-service-stack-and-testing.md) baseline (`Hummingbird 2` + `grpc-swift-2` + `postgres-nio`) until rewritten in Rust or Go (scheduled in `dev/roadmap.md`).
- **Database isolation:** Each service owns a single PostgreSQL schema and dedicated DB role (e.g., `identity`, `smiths`). Never query another service's schema directly.
- **Event & RPC contracts:** All NATS JetStream messages (`proto/forge/<domain>/v1/events.proto`) and internal synchronous gRPC services (`proto/forge/<domain>/v1/service.proto`, reserved for immediate service-to-service RPC per [ADR 0008](docs/adr/0008-internal-grpc-boundary.md)) are serialized with **Protobuf** generated from `rivendell-forge-docs/proto/` via `buf generate`. Never hand-write divergent payload structs. Keep internal gRPC hops shallow (1 hop + deadlines), keep `domain/`/`app/` gRPC-free, and propagate Bearer JWT + `x-request-id` metadata.
- **Idempotency:** Every event consumer persists processed `event_id` values inside its own Postgres schema transactionally with its state update.
- **AuthN/AuthZ:** Only `identity` handles passwords and signs JWTs (Ed25519). Other services verify JWTs statelessly via `identity`'s `/.well-known/jwks.json` endpoint and enforce RBAC claims.
- **Operational baseline:** Every service exposes `/healthz` (liveness), `/readyz` (DB + NATS readiness), and structured JSON logs.
- **Minimum test coverage:** Every active repository must maintain at least **85%** whole-repo test coverage (`make coverage`).
- **Slim OCI containers (Podman/Buildah):** Every service uses a multi-stage `Containerfile` producing a minimal, non-root image (`scratch` or `distroless/static:nonroot`, no shell/package manager):
  - **Go:** Static binary (`CGO_ENABLED=0`, `-trimpath -ldflags="-s -w"`).
  - **Rust:** Static `musl` binary with pure-Rust TLS (`rustls`, no OpenSSL) and stripped release symbols.
  - Because `scratch`/`distroless` has no `curl`/`sh`, provide a lightweight self-check flag (e.g., `--healthcheck`) when container healthchecks are needed.
- **Build little by little:** Avoid speculative abstractions or premature infra (e.g., no API gateway, OpenTelemetry, or Kubernetes until their designated slice).
