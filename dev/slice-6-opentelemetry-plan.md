# Slice 6 — OpenTelemetry & Distributed Observability

> **Status:** Planned (Draft — decisions to be locked via `/grill-me` + ADR 0012 before execution)  
> **Trigger:** Executed right after Slice 5 completes (Externalized YAML Config & OpenBao Secrets Vault), before building Slice 7 (`commissions`) and subsequent services.  
> **Related ADRs:** [ADR 0004](../docs/adr/0004-local-infra-and-messaging-reliability.md), [ADR 0006](../docs/adr/0006-go-service-stack-and-testing.md), [ADR 0007](../docs/adr/0007-rust-service-stack-and-testing.md), [ADR 0008](../docs/adr/0008-internal-grpc-boundary.md), [ADR 0009](../docs/adr/0009-web-ui-and-gateway-baseline.md), [ADR 0010](../docs/adr/0010-swift-service-stack-and-testing.md)

---

## 1. Why Slice 6 Is the Right Time

- **Clean refactored & configured baseline:** Slices 4–5 leave `identity` (Go), `smiths` (Rust), `materials` (Swift 6), and `web` (React/TS) cleanly modularized under SOLID/Hexagonal boundaries with ≥ 80% unit test coverage, typed YAML config, and OpenBao secrets — ideal adapter seams to wire OpenTelemetry without touching domain or application code.
- **Template for future services:** Introducing OpenTelemetry *before* `commissions` (Slice 7), `treasury` (Slice 9), `procurement` (Slice 10), and `lorekeeper` (Slice 12) ensures every new microservice and multi-hop flow (HTTP → gRPC `:9093` → Postgres → Outbox → NATS JetStream → consumer) ships with distributed tracing from day one.
- **Zero-cost local opt-in:** Per ADR 0004, observability infrastructure stays **opt-in** via a Podman Compose `--profile observability` flag so the default dev loop remains fast and lightweight when tracing is disabled (`OTEL_EXPORTER_OTLP_ENDPOINT` unset → no-op exporter).

---

## 2. Target Observability Architecture

```mermaid
flowchart LR
    GW["Caddy Gateway (:8080)<br/>W3C traceparent + X-Request-Id"] --> ID["identity (Go)<br/>OTel HTTP + pgx + NATS"]
    GW --> SM["smiths (Rust)<br/>tracing-opentelemetry + axum + sqlx + NATS"]
    GW --> MT["materials (Swift 6)<br/>swift-distributed-tracing + Hummingbird + gRPC"]

    ID -- "NATS JetStream<br/>(traceparent header)" --> SM
    ID -. "OTLP" .-> COL["OTel Collector / Local UI<br/>(--profile observability)"]
    SM -. "OTLP" .-> COL
    MT -. "OTLP" .-> COL
    GW -. "OTLP" .-> COL
```

### Core Technical Pillars

1. **Hexagonal Adapter Isolation:**
   - Keep `domain/` and `app/` free of OpenTelemetry exporter/SDK wiring; instrument at HTTP, gRPC, Postgres, Outbox, and NATS adapter boundaries plus `cmd/` / entrypoint bootstrap.
   - Preserve existing `X-Request-Id` / `correlation_id` / `causation_id` contracts alongside W3C Trace Context (`traceparent` / `tracestate`).
2. **End-to-End Trace Context Propagation:**
   - **HTTP:** Caddy gateway → `identity`, `smiths`, `materials` via W3C `traceparent`.
   - **Internal gRPC (`:9093`, ADR 0008):** `materials` gRPC interceptor extracts W3C trace context from gRPC metadata (ready for `commissions` → `materials` in Slice 7).
   - **Async NATS JetStream & Transactional Outbox:** Persist `traceparent` (or W3C trace context) alongside `outbox_events` / NATS headers so async producer → Outbox relay → JetStream → consumer spans link into a single distributed trace (parent or span link).
3. **Log-Trace Correlation:**
   - Enrich existing daily UTC JSONL logs (`LOG_DIR` + `stdout`) with `trace_id` and `span_id` whenever an active span exists, keeping local `infra/logs/` grep/jq workflows intact.
4. **Polyglot SDK Seams:**
   - **Go (`rivendell-forge-identity`):** `go.opentelemetry.io/otel` + `otelhttp` + OTLP exporter + `slog` trace_id/span_id handler + Postgres/NATS span helpers.
   - **Rust (`rivendell-forge-smiths`):** `opentelemetry` + `opentelemetry-otlp` + `tracing-opentelemetry` layer on existing `tracing` subscriber + `axum` / NATS propagation.
   - **Swift 6 (`rivendell-forge-materials`):** `swift-distributed-tracing` + `swift-otel` (OTLP gRPC/HTTP) wired into `ServiceGroup` lifecycle, Hummingbird 2 middleware, `grpc-swift-2` interceptor, and pure SwiftNIO NATS header propagation.
   - **Edge Gateway (`infra/caddy/Caddyfile`):** Native Caddy `tracing` directive (or aligned with Slice 12 gateway evolution).
5. **Opt-In Local Observability Profile (`infra/compose.yml`):**
   - Activated only when running `podman-compose --profile observability up -d`.
   - All services degrade cleanly to no-op tracing when `OTEL_EXPORTER_OTLP_ENDPOINT` is unset (zero impact on unit tests, integration tests, or default local runs).

---

## 3. Open Design Decisions (To Lock via `/grill-me` + ADR 0012)

Before starting implementation, align on five choices:

| Decision | Options | Initial Leaning |
| --- | --- | --- |
| **1. Signals Scope** | **A.** Traces first (plus `trace_id`/`span_id` in existing JSONL logs)<br/>**B.** Traces + Metrics (OTLP)<br/>**C.** Full Traces + Metrics + Logs via OTLP | **Option A** (or **B**) — traces + log correlation deliver the biggest polyglot distributed-systems value with minimal bloat; metrics can join if backend supports them out of the box. |
| **2. Local Observability Backend (`--profile observability`)** | **A.** **Jaeger v2** (single container, native OTLP, lightweight trace UI)<br/>**B.** **Grafana `otel-lgtm`** (all-in-one OTel Collector + Tempo + Prometheus + Loki + Grafana UI)<br/>**C.** **.NET Aspire Standalone Dashboard** (`mcr.microsoft.com/dotnet/aspire-dashboard` — ultra-light single-container OTLP UI for traces/metrics/logs)<br/>**D.** **OTel Collector + Jaeger** | Decide at Slice 6.0 based on RAM footprint vs. multi-signal UI richness (zero-cost OSS containers only). |
| **3. Outbox → NATS Async Trace Linking** | **A.** Store `traceparent` column (or metadata field) on `outbox_events` and propagate via NATS message headers (`HPUB`/`Nats-*`)<br/>**B.** Propagate via `EventMetadata` Protobuf field (`proto/forge/common/v1/envelope.proto`) | **Option A** (NATS headers + outbox column) keeps Protobuf domain contracts clean of transport telemetry; evaluate whether consumer spans use **child-of** or **span links**. |
| **4. Frontend / Browser Instrumentation** | **A.** Backend + Gateway only (browser remains untouched; gateway starts root span)<br/>**B.** Also add `@opentelemetry/sdk-trace-web` in `rivendell-forge-web` | **Option A** — keeps browser bundle tiny and avoids exposing an OTLP ingress endpoint to the browser; revisit only if needed. |
| **5. Sampling & No-Op Behavior** | **A.** `AlwaysOn` when `OTEL_EXPORTER_OTLP_ENDPOINT` is set, no-op when unset<br/>**B.** Configurable `OTEL_TRACES_SAMPLER` env var defaulting to `parentbased_always_on` | **Option B** (standard OTel env vars) with clean no-op when endpoint is empty. |

---

## 4. Proposed Incremental Execution Plan

*(Concrete file-level coding plans will live inside each service repository's own `dev/` folder when each sub-slice begins.)*

### Slice 6.0 — Alignment & Architecture Decision Record
- [ ] Run `/grill-me` to lock Decisions #1–#5 above.
- [ ] Author and accept **ADR 0012 — OpenTelemetry & Distributed Observability** (updating the observability section of [ADR 0004](../docs/adr/0004-local-infra-and-messaging-reliability.md)).
- [ ] Author `specs/006-opentelemetry-observability.md` defining env vars, W3C propagation rules (HTTP, gRPC, NATS/Outbox), log correlation fields, and E2E trace acceptance criteria.

### Slice 6.1 — Local Observability Stack & Gateway (`rivendell-forge-docs/infra/`)
- [ ] Add opt-in `--profile observability` service(s) to `infra/compose.yml` and wire `OTEL_EXPORTER_OTLP_ENDPOINT` / `OTEL_SERVICE_NAME` defaults.
- [ ] Enable W3C traceparent generation/propagation (and optional OTLP export) in `infra/caddy/Caddyfile`.

### Slice 6.2 — Instrument `rivendell-forge-identity` (Go)
- [ ] Wire OTel tracer/propagator bootstrap, HTTP middleware, Postgres/Outbox spans, NATS header injection, and `slog` `trace_id`/`span_id` enrichment (no-op when disabled).
- [ ] Add unit tests for propagation & no-op mode; verify `make vet`, `make test`, `make coverage`, `make test-integration`, and `make build-image`.

### Slice 6.3 — Instrument `rivendell-forge-smiths` (Rust)
- [ ] Wire `tracing-opentelemetry` + OTLP exporter, Axum HTTP trace extraction, Postgres/Outbox spans, and JetStream consumer `traceparent` extraction (linking Go `identity` → NATS → Rust `smiths` into one trace).
- [ ] Verify `cargo fmt`, `cargo clippy`, `make coverage`, `make test-integration`, and `make build-image`.

### Slice 6.4 — Instrument `rivendell-forge-materials` (Swift 6)
- [ ] Wire `swift-distributed-tracing` + OTLP exporter into `ServiceGroup`, Hummingbird 2 HTTP middleware, `grpc-swift-2` server interceptor, Outbox/NATS header injection, and `DailyJSONLogHandler` trace correlation.
- [ ] Verify `make test`, `make coverage`, `make test-integration`, and `make build-image`.

### Slice 6.5 — End-to-End Trace Verification & Documentation
- [ ] Run `podman-compose --profile observability up -d --build` and verify multi-hop traces end-to-end (Gateway → `identity` → Outbox → NATS → `smiths`; Gateway → `materials` HTTP & gRPC).
- [ ] Confirm default `podman-compose up -d` (without `--profile observability`) stays clean and zero-error.
- [ ] Fold finalized observability behavior into `specs/`, record metrics & learnings in `docs/retrospectives.md`, check off Slice 6 in `dev/roadmap.md`, and remove `dev/slice-6-opentelemetry-plan.md`.
