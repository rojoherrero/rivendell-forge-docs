# ADR 0007: Rust Service Baseline Stack and Testing Strategy

- **Status:** Accepted
- **Date:** 2026-12-13

## Context

Before implementing Slice 2 (`rivendell-forge-smiths` in Rust), we need consistent, lightweight defaults for HTTP, async runtime, PostgreSQL access, migrations, Protobuf codegen, NATS JetStream, error handling, testing, and slim OCI builds that mirror our Go baseline ([ADR 0006](0006-go-service-stack-and-testing.md)) and Pragmatic Hexagonal Architecture ([ADR 0005](0005-service-internal-architecture.md)).

## Decision

1. **Async Runtime, HTTP & Structured Logging:**
   - Use **`tokio`** as the async runtime.
   - Use **`axum`** + **`tower-http`** for REST/JSON handlers and middleware—clean custom extractors for stateless JWT/RBAC verification and native Tower compatibility for future OpenTelemetry instrumentation (if/when added).
   - Use **`tracing`** + **`tracing-subscriber`** configured for structured JSON logs.
2. **PostgreSQL & Migrations (Pure Rust / Zero C Dependencies):**
   - Use **`sqlx`** (`postgres`, `runtime-tokio`, `tls-rustls`, `uuid`, `chrono`) with **runtime** `sqlx::query` / `sqlx::query_as` calls—plain SQL, zero `libpq`/OpenSSL C dependencies (enabling clean static `musl` builds), and no live DB or `.sqlx/` offline cache required at compile time.
   - Use embedded **`sqlx::migrate!()`** so schema migrations execute directly from the single `distroless`/`scratch` binary on startup.
3. **NATS JetStream & Protobuf Codegen:**
   - Use **`async-nats`** (with `rustls`) for JetStream durable consumers and publishers.
   - Use **`prost`** / **`prost-types`** with generated code under `src/gen/proto/`, produced via **`buf generate`** (`docker.io/bufbuild/buf:latest` + `buf.build/community/neoeinstein-prost` plugin)—100% symmetric with Go and zero `protoc` installation required on host or in `Containerfile`.
4. **Stateless JWT/JWKS Verification & Error Handling:**
   - Fetch `identity`'s `/.well-known/jwks.json` using **`reqwest`** (`rustls-tls`, no OpenSSL) and cache active Ed25519 (`OKP`/`EdDSA`) public keys in memory (refreshing periodically and on unknown `kid`).
   - Use **`thiserror`** for typed domain error enums in `src/domain/` (enabling exhaustive HTTP status mapping in `adapter/http`) and **`anyhow`** only in the `src/main.rs` composition root.
5. **Two-Tier Testing & Compiler Guardrails:**
   - **Unit tests (`cargo test`):** Test `domain/` and `app/` in milliseconds using hand-written in-memory fakes of the outbound port traits (including an in-memory `UnitOfWork`/`TxScope`).
   - **Integration tests (`tests/`, marked `#[ignore]`):** Run via `cargo test -- --ignored` against Podman Compose Postgres + NATS (+ `identity`), with per-test cleanup so local dev data stays clean. Using `#[ignore]` ensures integration tests still compile-check on every `cargo test` run so they never bit-rot. (`testcontainers-rs` stays on the Slice 2.5 roadmap.)
   - **Mandatory quality gates:** `cargo clippy --all-targets -- -D warnings` and `cargo fmt --check`.
6. **Slim OCI Container Builds:**
   - Multi-stage `Containerfile` compiling statically on `docker.io/library/rust:alpine` (`musl` + `rustls`, `strip = true`, `lto = true`, `codegen-units = 1`) and copying the single binary into `gcr.io/distroless/static-debian12:nonroot`, supporting a `--healthcheck` CLI flag (configured in `compose.yml`).

## Consequences

- Rust and Go services share identical operational ergonomics: embedded migrations, `make gen-proto`, fast unit tests, Compose integration tests, JSON logs, `/healthz` + `/readyz` + `--healthcheck`, and sub-25 MB non-root `distroless` containers.
- Zero OpenSSL or `libpq` native linking issues during static Alpine/musl builds.
- Strict `clippy -D warnings` + `rustfmt` + exhaustive `thiserror` matching give strong automated guardrails for AI-generated Rust code.
