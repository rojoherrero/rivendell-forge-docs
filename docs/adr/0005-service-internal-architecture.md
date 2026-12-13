# ADR 0005: Pragmatic Hexagonal Architecture and Unit of Work

- **Status:** Accepted
- **Date:** 2026-12-13

## Context

Each microservice in **The Forge of Rivendell** combines multiple I/O boundaries (REST HTTP, PostgreSQL, NATS JetStream + Protobuf, cryptography/JWKS) with non-trivial domain invariants (e.g., last active steward protection, refresh-token family reuse revocation, idempotent worker provisioning). We also want an internal structure that maximizes clarity for both humans and AI coding agents across **Go** and **Rust**.

## Decision

1. **Pragmatic Hexagonal Architecture (Ports & Adapters):**
   - Keep business rules, entities, value types, and domain errors isolated in a pure core (`domain/` + `app/`) with **zero imports** of HTTP routers, database drivers (`pgx`/`sqlx`), NATS clients, or generated Protobuf types.
   - Define **outbound ports** in `app/` (consumer-defined interfaces in Go; traits in Rust) and implement them in `adapter/` (`http`, `postgres`, `nats`, `crypto`).
   - Keep DTO mapping lean: map only at adapter boundaries (HTTP JSON DTOs ↔ core; SQL rows ↔ core; Protobuf events ↔ core). Avoid redundant intermediate layers.
   - Wire all concrete adapters to the core solely in the composition root (`cmd/<service>/main.go` in Go; `src/main.rs` in Rust).

2. **Standard Directory Layouts:**
   - **Go services:**
     ```text
     cmd/<service>/main.go
     internal/
       domain/              # Entities, value types, domain errors, invariants
       app/                 # Application use cases + outbound Port interfaces (incl. UnitOfWork)
       adapter/
         http/              # REST handlers, middleware, JSON DTOs
         postgres/          # pgx repositories, UnitOfWork impl, SQL migrations
         nats/              # JetStream publisher/consumer + Protobuf mapping
         crypto/            # Password hashing, JWT/JWKS (where applicable)
       gen/proto/           # Generated via local `buf generate`
     ```
   - **Rust services:**
     ```text
     src/
       main.rs
       domain/              # Newtypes, enums, domain errors, invariants
       app/                 # Application use cases + outbound Port traits (incl. UnitOfWork)
       adapter/
         http/              # axum handlers, extractors, JSON DTOs
         postgres/          # sqlx repositories, UnitOfWork impl, SQL migrations
         nats/              # async-nats JetStream consumer/publisher + Protobuf mapping
       gen/proto/           # Generated via prost / `buf generate`
     ```

3. **Transactional Boundaries via `UnitOfWork` Port:**
   - Coordinate multi-repository atomic writes (e.g., deactivating an identity + revoking refresh tokens, recording `processed_events` + updating domain state, and later writing to a **Transactional Outbox** in Slice 2.5) through an explicit `UnitOfWork` port without leaking `pgx.Tx` or `sqlx::Transaction` into `app/` or `domain/`.
   - **Go idiom (closure-based):** `WithinTx(ctx, func(ctx context.Context, repos TxRepositories) error) error` — commits on `nil`, rolls back on error or panic.
   - **Rust idiom (scoped-handle-based):** `begin_tx().await -> Result<TxScope>` where `TxScope` exposes domain repository operations plus `commit(self).await` (dropping uncommitted rolls back automatically), avoiding ergonomic friction with async closure lifetimes (HRTBs).

## Consequences

- Domain and application logic can be unit-tested in milliseconds using in-memory fakes/implementations of ports without containers.
- Adapter integration tests focus cleanly on real PostgreSQL and NATS JetStream behavior.
- AI agents can work on narrow slices of the codebase (e.g., domain rules vs. SQL queries vs. HTTP validation) with minimal cross-layer context pollution.
- Adding the Slice 2.5 Transactional Outbox requires adding an outbox repository to `UnitOfWork` rather than redesigning use-case boundaries.
