# ADR 0004: Local Infrastructure, Schema Isolation, and Messaging Reliability

- **Status:** Accepted
- **Date:** 2026-12-13

## Context

We are building locally without Kubernetes for the foreseeable future and want a low-friction developer experience ("little by little") that still teaches sound distributed-systems boundaries and reliability patterns.

## Decision

1. **Shared Local Infrastructure (`rivendell-forge-docs/infra/`):**
   - Provide a shared Podman Compose (`compose.yml`) setup in `rivendell-forge-docs/infra/` running lightweight backing images: **`nats:2-scratch`** (or `alpine`) with JetStream enabled and **`postgres:17-alpine`**.
   - Each microservice receives its own **PostgreSQL schema and dedicated DB role** (e.g., `identity` schema owned by `identity_user`, `smiths` schema owned by `smiths_user`) initialized via Compose init scripts. Postgres permissions enforce that no service can read or write another service's tables.
   - Each microservice provides a multi-stage OCI **`Containerfile`** targeting `scratch` or `distroless/static:nonroot` (static Go `CGO_ENABLED=0` binaries; static Rust `musl` + `rustls` binaries) for minimal footprint and attack surface.
2. **Incremental Messaging Reliability:**
   - **Slices 1–2:** Use NATS JetStream durable consumers with explicit acks/retries plus **idempotent consumers** (each consumer records processed `event_id` values in a `processed_events` table inside its own schema within the same DB transaction as its domain state change).
   - **Hardening Step (Slice 2.5):** Once `identity` and `smiths` run end-to-end, introduce the **Transactional Outbox** pattern to eliminate the Postgres-to-NATS dual-write window.
3. **Lean Local Networking & Observability (Slices 1–2):**
   - Services expose direct local HTTP ports (no API gateway yet), structured JSON logging, and `/healthz` + `/readyz` endpoints.
   - Defer API gateway / reverse proxy and OpenTelemetry distributed tracing to **Slice 3**.

## Consequences

- Minimal RAM and setup overhead while preserving strict logical data ownership (easy to move to separate Postgres instances later).
- Avoids upfront boilerplate in Slice 1 while making reliability upgrades (Outbox, OpenTelemetry) deliberate, observable learning milestones.
