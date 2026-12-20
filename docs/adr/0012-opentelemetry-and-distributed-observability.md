# ADR 0012: OpenTelemetry and Distributed Observability

- **Status:** Accepted
- **Date:** 2026-12-19
- **Updates:** [ADR 0004](0004-local-infra-and-messaging-reliability.md) (Observability section)

## Context

Through Slices 1–5, **The Forge of Rivendell** established three polyglot backend microservices (`rivendell-forge-identity` in Go, `rivendell-forge-smiths` in Rust, and `rivendell-forge-materials` in Swift 6), a single-origin Caddy edge gateway (`:8080`), a React web console (`rivendell-forge-web`), structured daily-rolling JSONL logs (`LOG_DIR`), and end-to-end `X-Request-Id` / `correlation_id` propagation.

Before introducing multi-hop service-to-service workflows in Slice 7 (`commissions` → `materials` over internal gRPC `:9093` + NATS JetStream fan-out to `smiths` and `treasury`), we need standardized **OpenTelemetry** distributed tracing across Go, Rust, Swift 6, and Caddy while keeping:
1. Domain and application layers 100% free of OpenTelemetry SDK imports ([ADR 0005](0005-service-internal-architecture.md)).
2. The default local development loop (`infra/up.sh`) and all automated unit/integration test suites lightweight and zero-overhead when observability is disabled.
3. Configuration aligned with our typed YAML + env-override contract ([ADR 0011](0011-config-and-secrets-vault.md)).

## Decision

1. **Signals Scope — Distributed Traces + OTLP Structured Logs (plus local JSONL):**
   - Instrument **distributed traces** across the Caddy gateway and all backend microservices (`identity`, `smiths`, `materials`, and every future backend service).
   - Export **OTLP/HTTP structured logs** (`<otlp_endpoint>/v1/logs`) from all backend microservices alongside existing daily UTC JSONL logs (`stdout` + `LOG_DIR`), enriching local JSONL lines with `trace_id` (32-char lowercase hex) and `span_id` (16-char lowercase hex) whenever an active span exists. This delivers a single centralized UI for searching logs across all apps with 1-click Trace ↔ Log navigation while preserving local `infra/logs/` `jq` workflows and `X-Request-Id` / `correlation_id` / `causation_id` contracts.
   - Defer OTLP metrics until concrete dashboards or alerting needs justify the extra instrumentation.

2. **Opt-In Local Observability Backend — Grafana LGTM All-in-One (`--profile observability`):**
   - Add **Grafana `otel-lgtm`** (`docker.io/grafana/otel-lgtm:latest`) to `rivendell-forge-docs/infra/compose.yml` behind Compose `profiles: ["observability"]` (zero-cost OSS, single container bundling Grafana UI + OTel Collector + Tempo for traces + Loki for logs + Prometheus for metrics, pre-wired with Trace ↔ Log correlation).
   - Mount a persistent named volume (`lgtm_data:/data`) so traces, structured logs, metrics, and Grafana state survive container restarts (wiped only on `./up.sh --reset` or `./down.sh --reset`).
   - Expose local loopback ports only: `127.0.0.1:3000` (Grafana Web UI with `GF_AUTH_ANONYMOUS_ENABLED=true` & `GF_AUTH_ANONYMOUS_ORG_ROLE=Admin` for zero-login local dev), `127.0.0.1:4317` (OTLP/gRPC), and `127.0.0.1:4318` (OTLP/HTTP).
   - Support an ergonomic `infra/up.sh --observability` flag that activates `--profile observability` and enables OTLP/HTTP export on Caddy and all microservices (`http://otel-lgtm:4318`). When omitted, `otel-lgtm` is not started (zero RAM overhead), OTLP endpoints stay empty, and every service runs with a silent no-op tracer and local-only JSONL logging (zero background connection errors).

3. **OTLP Transport & Polyglot SDK Baseline:**
   - **Microservices (`identity`, `smiths`, `materials`):** Export traces (`<endpoint>/v1/traces`) and structured logs (`<endpoint>/v1/logs`) over **OTLP/HTTP + Protobuf** (`http://otel-lgtm:4318`) using W3C Trace Context (`traceparent`, `tracestate`) propagation:
     - **Go (`identity`):** `go.opentelemetry.io/otel` + `otlptracehttp` + `otlploghttp` + `otelslog` fan-out handler alongside existing `slog` JSONL writer (injecting `trace_id`/`span_id` from `context.Context`).
     - **Rust (`smiths`):** `opentelemetry` + `opentelemetry_sdk` + `opentelemetry-otlp` (`http-proto` + `reqwest-rustls`, traces + logs, reusing the existing pure-Rust `reqwest`/`rustls` stack with zero `tonic` bloat) + `tracing-opentelemetry` + `opentelemetry-appender-tracing` layered on the existing `tracing-subscriber` JSON pipeline.
     - **Swift 6 (`materials`):** `swift-distributed-tracing` + `swift-otel` (native Swift 6 OTLP/HTTP + Protobuf for traces + logs, zero `grpc-swift` v1 conflicts) wired into `ServiceGroup` lifecycle, `MultiplexLogHandler` teeing `JSONDailyLogHandler` + OTel log handler, Hummingbird 2 middleware, and `grpc-swift-2` server interceptor.
   - **Edge Gateway (`caddy`):** Native Caddy `tracing` directive exporting **OTLP/HTTP** (`http://otel-lgtm:4318`) and starting root W3C `traceparent` spans at `:8080`, activated only when observability mode is enabled so default runs emit zero exporter errors.
   - **Frontend (`rivendell-forge-web`):** Untouched — Caddy starts the root span, keeping the browser bundle small and avoiding browser-facing OTLP ingress.

4. **Hexagonal Isolation & Async Outbox/NATS Propagation (`child-of`):**
   - Keep `domain/` and `app/` packages completely free of OpenTelemetry exporter/SDK imports. Context flows through existing idiomatic ambient carriers (`context.Context` in Go, `tracing::Span::current()` in Rust, `ServiceContext.current` TaskLocal in Swift 6) and is read only at adapter boundaries.
   - Add `traceparent TEXT NOT NULL DEFAULT ''` and `tracestate TEXT NOT NULL DEFAULT ''` columns to each service's `outbox_events` table. Keep Protobuf domain envelopes (`proto/forge/common/v1/envelope.proto`) clean of transport telemetry.
   - When enqueueing an outbox row inside a request transaction, the Postgres outbox adapter captures the active W3C `traceparent`/`tracestate`. The outbox relay creates a `PRODUCER` span (child-of the captured request context) and injects W3C `traceparent` / `tracestate` into NATS `HPUB` headers alongside `Nats-Msg-Id`.
   - Event consumers (starting with `smiths`) extract W3C headers from incoming NATS messages and start a `CONSUMER` span as **child-of** the remote producer span so multi-hop async flows (`gateway → identity → outbox → NATS → smiths`) render as a single unified waterfall trace in Grafana Tempo.
   - Exclude `/healthz` and `/readyz` probes from span creation to prevent periodic container healthcheck noise in Tempo.

5. **YAML Configuration, Standard `OTEL_*` Overrides & Sampling:**
   - Extend each service's typed YAML configuration ([ADR 0011](0011-config-and-secrets-vault.md)) with an `observability:` block (`service_name`, `otlp_endpoint`, `sampler`, `sampler_arg`), keeping `otlp_endpoint: ""` by default (clean no-op).
   - Honor standard OpenTelemetry environment variables at Layer 3 precedence: `OTEL_SERVICE_NAME`, `OTEL_EXPORTER_OTLP_ENDPOINT`, `OTEL_TRACES_SAMPLER` (default `parentbased_always_on`), and `OTEL_TRACES_SAMPLER_ARG` (default `1.0`).

## Consequences

- **Unified persistent polyglot visibility:** A single API call at `http://localhost:8080` produces an end-to-end distributed trace in Tempo AND centralized structured logs in Loki across Caddy, Go, Postgres/Outbox, NATS JetStream, Rust, and Swift 6 (HTTP and gRPC) inside one Grafana UI (`http://localhost:3000`), persisted across restarts in `lgtm_data` while remaining correlated 1:1 with `infra/logs/*.log` via `trace_id`.
- **Clean Hexagonal & Protobuf boundaries:** No OTel SDK types leak into `domain/`, `app/`, or `proto/` contracts; future services (`commissions`, `treasury`, `procurement`, `lorekeeper`) follow the exact same adapter pattern from day one.
- **Zero default dev/test overhead:** Default `infra/up.sh`, `make test`, `make coverage`, and `make test-integration` run completely LGTM-free with silent no-op tracing/log export.
- **Trade-offs:** `grafana/otel-lgtm` uses more RAM when active (~350–500 MB vs ~120 MB for an ephemeral in-memory dashboard), in exchange for persistent trace & log storage, industry-standard Grafana/Tempo/Loki tooling, and zero custom OTel Collector/auth plumbing. Using `child-of` across async NATS consumers favors single-waterfall readability in Tempo over strict OTel messaging fan-out Span Links (acceptable for our bounded-context event flows; can be switched per consumer later if batch consumers are introduced). OTLP metrics remain deferred until needed (Prometheus is already bundled when ready).
