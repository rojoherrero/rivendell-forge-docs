# Slice 6 Spec — OpenTelemetry & Distributed Observability

> [!NOTE]
> **Post-Slice 6 Evolution:** In Slice 8 ([Spec 008](008-commissions-service.md)), `rivendell-forge-commissions` (Go) joined OTLP/HTTP traces & logs + `otelgrpc` client propagation to `materials:9093`. In Slice 9 ([ADR 0014](../adr/0014-edge-gateway-and-lean-bff.md), [Spec 009](009-edge-gateway-bff.md)), edge gateway root tracing migrated from Caddy (`tracing.*.caddy`) to pure-Rust OTel OTLP/HTTP instrumentation inside `rivendell-forge-gateway`. In Slice 12 ([Spec 004](004-materials-service.md), [ADR 0015](../adr/0015-consolidate-backend-to-go-and-rust.md)), `rivendell-forge-materials` migrated from `swift-otel` to pure-Rust OTel `0.33` OTLP/HTTP (`axum` + `tonic` W3C propagation + outbox `PRODUCER` spans). The historical Slice 6 spec is preserved below.

> **Status:** Implemented (2026-12-20) *(Decisions locked in [ADR 0012](../adr/0012-opentelemetry-and-distributed-observability.md))*  
> **Depends on:** [ADR 0004](../adr/0004-local-infra-and-messaging-reliability.md), [ADR 0005](../adr/0005-service-internal-architecture.md), [ADR 0006](../adr/0006-go-service-stack-and-testing.md), [ADR 0007](../adr/0007-rust-service-stack-and-testing.md), [ADR 0008](../adr/0008-internal-grpc-boundary.md), [ADR 0009](../adr/0009-web-ui-and-gateway-baseline.md), [ADR 0010](../adr/0010-swift-service-stack-and-testing.md), [ADR 0011](../adr/0011-config-and-secrets-vault.md), [ADR 0012](../adr/0012-opentelemetry-and-distributed-observability.md).

---

## 1. Goals

1. Provide an **opt-in** local persistent observability stack (**Grafana `otel-lgtm`**) in `infra/compose.yml` (`--profile observability` / `infra/up.sh --observability`) showing **Tempo Traces** and **Loki Structured Logs** in one Grafana web UI (`http://localhost:3000`, persisted via `lgtm_data:/data`) with zero runtime or log-error impact when disabled.
2. Propagate **W3C Trace Context** (`traceparent` / `tracestate`) end-to-end across:
   - Edge HTTP: Caddy Gateway (`:8080`) → `identity` (`:8081`), `smiths` (`:8082`), `materials` (`:8083`)
   - Internal gRPC: `materials` (`:9093`) server interceptor extracting W3C metadata (ready for `commissions` in Slice 7)
   - Outbound HTTP: JWKS fetches (`smiths` / `materials` → `identity`)
   - Async Messaging: Transactional Outbox (`outbox_events`) → Outbox Relay → NATS JetStream (`HPUB` headers) → JetStream Consumer (`smiths`)
3. Export **native OTLP/HTTP structured logs** (`<otlp_endpoint>/v1/logs`) from all backend microservices into Grafana Loki (correlated with Tempo traces via `trace_id`/`span_id`) *while* continuing to write daily UTC JSONL logs (`stdout` + `LOG_DIR`) enriched with `trace_id` and `span_id`, preserving `X-Request-Id`, `correlation_id`, and `causation_id`.
4. Keep `domain/`, `app/`, and `proto/` contracts 100% free of OpenTelemetry SDK dependencies.

## 2. Non-Goals

- OTLP Metrics export (traces + OTLP structured logs + local JSONL correlation in Slice 6; metrics deferred until needed).
- Browser/frontend instrumentation in `rivendell-forge-web` (Caddy originates the root span).
- Modifying `proto/forge/common/v1/envelope.proto` (`traceparent`/`tracestate` travel in outbox DB columns and NATS headers).
- Requiring Grafana LGTM for unit tests (`make test`, `make coverage`) or ephemeral integration tests (`make test-integration`).

---

## 3. Configuration Contract (YAML + `OTEL_*` Env Overrides)

Every backend service extends `config/default.yaml` (ADR 0011) with an `observability` block:

```yaml
observability:
  service_name: rivendell-forge-<service>
  otlp_endpoint: ""              # Empty => silent no-op tracer (default)
  sampler: parentbased_always_on # Standard OTel sampler name
  sampler_arg: 1.0               # Sampling ratio in [0.0, 1.0] for ratio samplers
```

### Standard Environment Variable Overrides (Layer 3 Precedence)

| Env Var | Overrides YAML Field | Default | Validation / Notes |
| --- | --- | --- | --- |
| `OTEL_SERVICE_NAME` | `observability.service_name` | `rivendell-forge-<service>` | Must be non-empty |
| `OTEL_EXPORTER_OTLP_ENDPOINT` | `observability.otlp_endpoint` | `""` (disabled / no-op) | When non-empty, must be a valid `http://` or `https://` URL (e.g. `http://otel-lgtm:4318`) |
| `OTEL_TRACES_SAMPLER` | `observability.sampler` | `parentbased_always_on` | Allowed: `always_on`, `always_off`, `traceidratio`, `parentbased_always_on`, `parentbased_always_off`, `parentbased_traceidratio` |
| `OTEL_TRACES_SAMPLER_ARG` | `observability.sampler_arg` | `1.0` | Float in `0.0..=1.0` (inclusive) |

### No-Op & Shutdown Semantics

- When `observability.otlp_endpoint` is empty (the default), the service installs a **no-op** tracer provider and local-only JSONL logging — zero background HTTP/gRPC export threads, zero connection attempts, zero warning logs.
- When `observability.otlp_endpoint` is set, the service initializes batched OTLP/HTTP Protobuf exporters targeting `<otlp_endpoint>/v1/traces` and `<otlp_endpoint>/v1/logs` (preserving standard OTel base-URL semantics) and flushes pending spans and log records on graceful shutdown (`SIGTERM`/`SIGINT`).
- Startup config logging logs `observability.service_name`, `observability.otlp_endpoint` (or `"disabled"`), and `observability.sampler` (none are secrets).

---

## 4. Local Observability Stack & Gateway (`rivendell-forge-docs/infra/`)

### 4.1 Grafana LGTM All-in-One (`infra/compose.yml`)

- Service: `otel-lgtm`
- Image: `docker.io/grafana/otel-lgtm:latest`
- Profile: `profiles: ["observability"]`
- Environment:
  - `GF_AUTH_ANONYMOUS_ENABLED=true` (local loopback dev convenience)
  - `GF_AUTH_ANONYMOUS_ORG_ROLE=Admin`
- Volumes:
  - `lgtm_data:/data` (persists Tempo traces, Loki logs, Prometheus metrics, and Grafana state across restarts)
- Ports (loopback only):
  - `127.0.0.1:3000:3000` — Grafana Web UI (Explore / Drilldown: Tempo Traces + Loki Logs + Prometheus Metrics)
  - `127.0.0.1:4317:4317` — OTLP/gRPC receiver (optional local loopback ingress)
  - `127.0.0.1:4318:4318` — OTLP/HTTP receiver (internal Compose address: `http://otel-lgtm:4318`, used by Caddy gateway and Go, Rust, and Swift services)
- Logs: `k8s-file` → `infra/logs/otel-lgtm.log` (`max-size: 10mb`).

### 4.2 Activation & Default Mode

- **Default mode (`./up.sh` or `podman-compose up -d`):**
  - `otel-lgtm` does not start.
  - `OTEL_EXPORTER_OTLP_ENDPOINT` is empty for `identity`, `smiths`, `materials`.
  - Caddy uses its standard tracing-free snippet (`tracing.disabled.caddy`) so zero OTLP connection errors appear in `infra/logs/gateway.log`.
- **Observability mode (`./up.sh --observability`):**
  - Activates `--profile observability` (starting `otel-lgtm`).
  - Sets `OTEL_EXPORTER_OTLP_ENDPOINT=http://otel-lgtm:4318` on `identity`, `smiths`, and `materials`.
  - Enables Caddy's native `tracing` directive (`tracing.enabled.caddy`) pointing at `http://otel-lgtm:4318` (`OTEL_SERVICE_NAME=rivendell-forge-gateway`), generating W3C `traceparent` headers on incoming requests and forwarding them upstream.

---

## 5. Propagation, Spans & Log Correlation Rules

### 5.1 HTTP Server Spans (`identity`, `smiths`, `materials`)

- Extract incoming W3C `traceparent` and `tracestate` headers (case-insensitive).
- **Health probe exclusion:** Do not create spans for `/healthz` or `/readyz` requests to avoid flooding Tempo with periodic container healthchecks.
- Record core semantic attributes: `http.request.method`, `url.path` (or `http.route`), `http.response.status_code`, and `forge.request_id` (matching `X-Request-Id`).
- Mark span status as `ERROR` on `5xx` responses.

### 5.2 Internal gRPC Server Spans (`materials:9093`)

- `grpc-swift-2` server interceptor extracts W3C `traceparent` and `tracestate` from incoming gRPC metadata.
- Creates a `SERVER` span named after the RPC method (`forge.materials.v1.MaterialsService/<Method>`) with `rpc.system=grpc`, `rpc.service`, `rpc.method`, and `forge.request_id` (`x-request-id` metadata if present).
- Marks span status as `ERROR` on non-OK gRPC error codes (or internal/unavailable server errors).

### 5.3 Outbound HTTP Client Spans (JWKS Fetch)

- When `smiths` or `materials` fetches `/.well-known/jwks.json` from `identity`, inject W3C `traceparent`/`tracestate` headers onto the outbound HTTP request so JWKS refresh calls link to the upstream span when triggered during request handling.

### 5.4 Postgres & Transactional Outbox → NATS JetStream (`child-of`)

- **Database migration (`outbox_events`):** Add `traceparent TEXT NOT NULL DEFAULT ''` and `tracestate TEXT NOT NULL DEFAULT ''` to `outbox_events` in `identity`, `smiths`, and `materials`.
- **Capture on enqueue (Adapter boundary only):**
  - Go (`identity`): Postgres outbox adapter extracts W3C `traceparent`/`tracestate` from `ctx` via `otel.GetTextMapPropagator().Inject(...)`.
  - Rust (`smiths`): Postgres outbox adapter extracts W3C `traceparent`/`tracestate` from `tracing::Span::current().context()`.
  - Swift 6 (`materials`): Postgres outbox adapter extracts W3C `traceparent`/`tracestate` from `ServiceContext.current` via `InstrumentationSystem.instrument.inject(...)`.
  - `domain/` and `app/` remain completely untouched and OTel-free.
- **Publish from Outbox Relay (`PRODUCER` span):**
  - Reconstruct remote parent context from the row's `traceparent`/`tracestate` (when non-empty).
  - Start a `PRODUCER` span (`<subject> publish`, attributes: `messaging.system=nats`, `messaging.destination.name=<subject>`, `messaging.message.id=<event_id>`, `forge.correlation_id`).
  - Inject the producer span's W3C `traceparent` and `tracestate` into NATS `HPUB` headers alongside `Nats-Msg-Id`.
- **Consume in JetStream Consumer (`CONSUMER` span — `smiths`):**
  - Extract W3C `traceparent`/`tracestate` from incoming NATS message headers.
  - Start a `CONSUMER` span (`<subject> process`) as **child-of** the extracted remote parent context, recording `messaging.system=nats`, `messaging.destination.name=<subject>`, `messaging.message.id=<event_id>`, and `forge.correlation_id`.
  - Wrap downstream handler & Postgres transaction work in this span so DB/outbox operations inherit the same trace ID.

### 5.5 Structured OTLP Logs & Local JSONL Correlation

- When `observability.otlp_endpoint` is non-empty, each backend service tees structured log records to **both**:
  1. Existing local JSONL writer (`stdout` + daily UTC `LOG_DIR` file), and
  2. OTLP/HTTP Protobuf log exporter (`<otlp_endpoint>/v1/logs`) carrying `service.name` and automatic active `TraceId`/`SpanId` correlation so all apps' logs appear in Grafana Loki with 1-click links to the owning Tempo trace.
- In local JSONL logs, whenever an active span has a valid `TraceID` and `SpanID`, include top-level JSON fields:
  - `"trace_id": "<32-char lowercase hex>"`
  - `"span_id": "<16-char lowercase hex>"`
- When no active span exists (or tracing is no-op), omit `trace_id` and `span_id` (do not emit all-zero `00000000000000000000000000000000` placeholders).
- Keep existing fields (`time`/`timestamp`, `level`, `msg`/`message`, `service`, `request_id`, `correlation_id`) intact.

---

## 6. Acceptance Criteria

- [x] **ADR 0012** accepted and **ADR 0004** observability section updated.
- [x] **Default mode clean:** `infra/up.sh` (without `--observability`) starts without `otel-lgtm`, all healthchecks pass, and zero OTLP connection errors appear in `gateway`, `identity`, `smiths`, or `materials` logs.
- [x] **Observability mode clean:** `infra/up.sh --observability` starts **Grafana LGTM** (`http://localhost:3000`, persistent `lgtm_data:/data`) alongside the full stack.
- [x] **Multi-hop HTTP → Outbox → NATS → Consumer trace:** Creating a smith identity via `POST http://localhost:8080/v1/identities` produces **one unified trace** in Grafana Tempo containing spans from `rivendell-forge-gateway` → `rivendell-forge-identity` (HTTP + Outbox publish) → `rivendell-forge-smiths` (JetStream consumer + DB transaction), sharing the exact same `trace_id`.
- [x] **Centralized OTLP structured logs & persistence:** Grafana Loki receives correlated logs from `rivendell-forge-identity` (Go), `rivendell-forge-smiths` (Rust), and `rivendell-forge-materials` (Swift 6), linked by `trace_id` to their Tempo traces, and both traces and logs persist across container restarts (`lgtm_data`).
- [x] **Materials HTTP & gRPC traces:** Calling `GET/POST http://localhost:8080/v1/materials` produces a linked `rivendell-forge-gateway` → `rivendell-forge-materials` trace (plus outbox publish span on write/low-stock); unit tests verify gRPC interceptor W3C extraction on `:9093`.
- [x] **Local JSONL log-trace correlation:** JSONL logs in `infra/logs/{identity,smiths,materials}-YYYY-MM-DD.log` contain matching `trace_id` and `span_id` fields.
- [x] **Quality & Coverage gates preserved:** All 3 backend repos pass unit tests, linter/vet checks, `make coverage` (≥ 80% maintained), Vault-free & LGTM-free `make test-integration`, and minimal non-root OCI `make build-image`.
