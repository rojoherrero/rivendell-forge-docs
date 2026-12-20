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
3. **Lean Local Networking & Observability:**
   - Services expose direct local HTTP ports (API gateway / reverse proxy deferred to **Slice 3**), structured JSON logging (`log/slog` in Go, `tracing` JSON in Rust) to `stdout`, and `/healthz` + `/readyz` endpoints.
   - Persist service logs locally under `rivendell-forge-docs/infra/logs/<service>-YYYY-MM-DD.log` (gitignored) via an optional `LOG_DIR` env var in each microservice that tees pure JSONL to `stdout` and a UTC daily-rolling file (mounted via `./logs:/var/log/forge:z` with `keep-id:uid=65532,gid=65532` in `compose.yml`); backing infra containers (`postgres`, `nats`) write to `infra/logs/<service>.log` via Podman's `k8s-file` driver (`max-size: 10mb`). When `LOG_DIR` is unset (CI, future Kubernetes), services stay pure `stdout`-only.
   - Standardize lightweight request/workflow tracing via end-to-end **`X-Request-Id` / `correlation_id`** (and `causation_id`) propagation across HTTP/gRPC headers, structured JSON logs, and NATS `EventMetadata`—giving cross-service traceability without extra SDK or infrastructure overhead.
   - Defer **OpenTelemetry** distributed tracing until ~2+ additional services are in place (e.g., `commissions` and internal gRPC `materials`, or `lorekeeper`) so multi-hop call depth justifies the SDK/collector complexity. *(Implemented in Slice 6 via [ADR 0012](0012-opentelemetry-and-distributed-observability.md): opt-in Grafana LGTM all-in-one stack under `--profile observability` with persistent `/data` volume, W3C trace propagation across HTTP/gRPC/Outbox/NATS, native OTLP/HTTP structured log export alongside local JSONL `trace_id`/`span_id` correlation, and clean no-op when disabled.)*

## Consequences

- Minimal RAM, binary size, and setup overhead while preserving strict logical data ownership (easy to move to separate Postgres instances later).
- Avoids premature observability boilerplate while still enabling cross-service debugging via structured JSON logs and `correlation_id` / `causation_id`, keeping reliability upgrades (Outbox) and future OpenTelemetry tracing as deliberate, well-timed milestones.
