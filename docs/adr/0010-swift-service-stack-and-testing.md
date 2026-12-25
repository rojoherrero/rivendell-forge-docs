# ADR 0010: Swift Service Baseline Stack and Testing Strategy

- **Status:** Superseded by [ADR 0015](0015-consolidate-backend-to-go-and-rust.md) (Swift frozen on 2026-12-25; `rivendell-forge-materials` maintenance-only pending Slice 12 Rust rewrite)
- **Date:** 2026-12-13

## Context

Before implementing `rivendell-forge-materials` in **Swift** (designated in [ADR 0008](0008-internal-grpc-boundary.md) as our first service exposing an internal synchronous gRPC API alongside REST and NATS JetStream events), we need consistent, lightweight defaults for HTTP, gRPC, service lifecycle, PostgreSQL access, migrations, Protobuf codegen, NATS JetStream publishing, stateless JWT/JWKS auth, daily JSONL logging, testing, and slim OCI builds that mirror our Go ([ADR 0006](0006-go-service-stack-and-testing.md)) and Rust ([ADR 0007](0007-rust-service-stack-and-testing.md)) baselines and Pragmatic Hexagonal Architecture ([ADR 0005](0005-service-internal-architecture.md)).

## Decision

1. **Swift 6 Concurrency, HTTP, gRPC & Unified Lifecycle:**
   - Target **Swift 6** with strict concurrency checking (`Sendable` across ports, adapters, and domain types; native `async/await` throughout—no `EventLoopFuture` boilerplate).
   - Use **Hummingbird 2** (`:8083` for `materials`) for external REST/JSON endpoints and middleware.
   - Use **`grpc-swift-2`** (`GRPCCore` + `GRPCNIOTransportHTTP2` + `GRPCProtobuf`, `:9093` for `materials`) for internal synchronous gRPC services, exposing gRPC health checking (`grpc.health.v1`) and dev-mode server reflection.
   - Use **`swift-service-lifecycle`** (`ServiceGroup`) to orchestrate the HTTP server, gRPC server, PostgreSQL connection pool, Transactional Outbox relay, and background workers (e.g., reservation TTL sweeper) under a single graceful `SIGTERM`/`SIGINT` shutdown lifecycle.
2. **PostgreSQL, Migrations & Hexagonal `UnitOfWork`:**
   - Use **`postgres-nio`** (`PostgresClient`) with raw parameterized SQL queries and an embedded SQL migration runner (mirroring `sqlx` runtime queries + embedded migrations in Rust; no ORM magic).
   - Model the Hexagonal `UnitOfWork` port using a scoped transaction closure (`withTransaction`) wrapping `PostgresConnection.withTransaction`, keeping `domain/` and `app/` free of `PostgresNIO`, Hummingbird, gRPC, NATS, and Protobuf imports.
   - Persist outbound domain events atomically into `outbox_events` within the same transaction and relay them asynchronously with `FOR UPDATE SKIP LOCKED` and bounded exponential backoff.
3. **Protobuf Codegen & NATS JetStream:**
   - Generate Swift Protobuf and `grpc-swift-2` stubs from `rivendell-forge-docs/proto/` via **`buf generate`** (`buf.build/apple/swift` + `buf.build/grpc/swift-2` plugins) into `Sources/MaterialsCore/Gen/Proto/`, keeping codegen 100% symmetric with Go and Rust.
   - Use a lightweight, zero-C-dependency **pure SwiftNIO NATS 2.x wire-protocol client** (`NIOAsyncChannel` speaking `CONNECT`, `SUB`, `HPUB`, `PING`/`PONG`) for JetStream producers (such as `materials`): ensures streams via `$JS.API.STREAM.CREATE.<STREAM>` and publishes via `HPUB` with `Nats-Msg-Id` headers, verifying JetStream `PubAck` JSON responses and deduplication. *(Avoids `nats-io/nats.swift` → `nkeys.swift` → `swift-sodium`, which requires system `libsodium-devel` C headers on Linux.)*
4. **Stateless Ed25519 JWT/JWKS Verification & Structured Logging:**
   - Verify `Authorization: Bearer` JWTs statelessly using **`swift-crypto`** (`Curve25519.Signing.PublicKey`) against `identity`'s `/.well-known/jwks.json` cached in memory (with periodic refresh + on-demand refresh for unknown `kid`), shared across both HTTP middleware and a gRPC server interceptor.
   - Use **`swift-log`** configured for structured JSON output with an optional `LOG_DIR` UTC daily-rolling JSONL writer (`<service>-YYYY-MM-DD.log`, tee'd to `stdout` when set, pure `stdout` when unset), matching `identity` and `smiths`.
5. **Two-Tier Testing:**
   - **Unit tests (`swift test`):** Test `Domain/` and `App/` in milliseconds using hand-written in-memory fakes of the `UnitOfWork` and outbound ports (Swift Testing / XCTest).
   - **Integration tests (gated by env flag, e.g., `RUN_INTEGRATION_TESTS=1 swift test`):** Run against Podman Compose Postgres + NATS verifying schema isolation (`materials_user` denied access to `identity`/`smiths`), gRPC atomic reserve/consume/release/expire, REST CRUD/adjustments, and Outbox → `FORGE_MATERIALS` JetStream publishing, with deterministic cleanup.
6. **Host Toolchain & Reproducible OCI Builds:**
   - Local development on Fedora uses native `dnf install swift-lang` (matching host `glibc`/`libicu` ABI).
   - Multi-stage `Containerfile` builds on official `docker.io/library/swift:6.3-noble` and copies the release binary into a non-root `docker.io/library/swift:6.3-noble-slim` runtime image supporting `--healthcheck` (configured in `compose.yml`). Static Linux `musl` SDK (`distroless/static`) remains an optional future optimization once the Swift stack is battle-tested.

## Consequences

- **Polyglot ergonomic parity:** Swift services share the exact same operational contract as Go and Rust—Hexagonal `UnitOfWork`, Transactional Outbox, `buf generate`, JSON logs + `LOG_DIR` daily rolling, `/healthz` + `/readyz` + `--healthcheck`, and fast unit + Compose integration tests.
- **Zero C++ gRPC or ORM bloat:** `grpc-swift-2` and `postgres-nio` are pure Swift on SwiftNIO with native Swift 6 structured concurrency.
- **Zero system C dependencies:** `grpc-swift-2`, `postgres-nio`, and the pure SwiftNIO NATS 2.x JetStream producer require no `libsodium-devel` or C++ gRPC headers on host or inside OCI builder/runtime images, while still delivering genuine JetStream persistence and `Nats-Msg-Id` deduplication.
