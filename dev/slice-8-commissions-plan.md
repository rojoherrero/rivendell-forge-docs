# Slice 8 — Commissions Service (`rivendell-forge-commissions`) Plan

> **Status:** Draft Plan (2026-12-20) — Repo Cloned & Spec 008 Drafted, Implementation Not Started  
> **Spec & Per-Repo Plans:** [Spec 008](../specs/008-commissions-service.md), `rivendell-forge-commissions/dev/slice-8-commissions-plan.md`, `rivendell-forge-web/dev/slice-8-commissions-ui-plan.md`  
> **Depends on:** [ADR 0001](../docs/adr/0001-tech-stack-and-messaging.md), [ADR 0002](../docs/adr/0002-polyrepo-and-contracts.md), [ADR 0003](../docs/adr/0003-auth-and-workforce-boundary.md), [ADR 0004](../docs/adr/0004-local-infra-and-messaging-reliability.md), [ADR 0005](../docs/adr/0005-service-internal-architecture.md), [ADR 0006](../docs/adr/0006-go-service-stack-and-testing.md), [ADR 0008](../docs/adr/0008-internal-grpc-boundary.md), [ADR 0009](../docs/adr/0009-web-ui-and-gateway-baseline.md), [ADR 0011](../docs/adr/0011-config-and-secrets-vault.md), [ADR 0012](../docs/adr/0012-opentelemetry-and-distributed-observability.md).

---

## 1. Locked Design Decisions

| # | Decision | Locked Choice |
| --- | --- | --- |
| **1** | **Service Stack** | **Go** (`net/http` + `log/slog`, `pgx/v5` + `sqlc`, embedded `goose`, `google.golang.org/grpc` + `otelgrpc`, `nats.go`, OTel v1.48.0) per [ADR 0006](../docs/adr/0006-go-service-stack-and-testing.md) & [ADR 0008](../docs/adr/0008-internal-grpc-boundary.md). Balances the polyglot fleet (2 Go, 1 Rust, 1 Swift) and gives first-class `otelgrpc` client tracing against Swift `materials:9093`. |
| **2** | **Reservation Lifecycle** | **Reserve on staff approval → Consume on forging start → Release on cancel** — matches `materials` gRPC's staff-only RBAC (`steward`, `master_smith`, `smith`) and real forge smelting physics. |
| **3** | **Smiths Coordination** | **Local read-model projection in `commissions` only** — durable JetStream consumer (`DeliverAll`) on `FORGE_SMITHS` populates `commissions.smith_projections` to validate & surface active smiths, ranks, specialties, and live availability with zero sync HTTP coupling. `rivendell-forge-smiths` remains untouched in Slice 8. |
| **4** | **Expired Reservations** | **Consume `FORGE_MATERIALS` (`forge.materials.v1.released` with `expired == true`)** — transitions affected `approved` commissions to `materials_expired` so staff can cleanly re-reserve or cancel. |
| **5** | **Treasury / Quote Hooks** | **Include optional pricing/quote fields now** (`quoted_amount`, `quoted_currency`, `quoted_at`, plus `CommissionQuoted` event) so Slice 10 (`treasury`) plugs in with zero schema churn. |
| **6** | **Staff UI (MFE-Native)** | **Build Staff `/commissions` views directly as a Microfrontend remote** (following the Slice 7 MFE blueprint) via OpenAPI TypeScript codegen (`openapi/commissions-v1.yaml`), role-aware drawers/modals, and material/smith pickers — plus thin route/nav & live health dot wiring in `rivendell-forge-web` App Shell. |
| **7** | **Local Mocking** | **Deferred** (not in Slice 8; keep unit fakes + real ephemeral `compose.test.yml` + full Compose E2E). |
| **8** | **Day-One Platform Parity** | Built from day one with Slice 4 SOLID/SRP (≤ 350 LOC ceiling, ≥ 80% coverage), Slice 5 YAML + OpenBao `*_FILE` secrets, and Slice 6 OTel OTLP/HTTP traces & logs + JSONL `trace_id`/`span_id` correlation. |

---

## 2. System Topology & Integration Boundaries

```mermaid
flowchart LR
    Web["Commissions MFE Remote +<br/>rivendell-forge-web App Shell"] -->|"REST/JSON + Bearer JWT"| GW["Caddy Gateway (:8080)<br/>/v1/commissions* & /health/commissions"]
    GW -->|"HTTP + X-Request-Id + traceparent"| COMM["rivendell-forge-commissions<br/>(Go :8084)"]

    COMM -->|"commissions_user"| PG[("Postgres<br/>schema: commissions")]
    COMM -. "Fetch & cache JWKS" .-> ID["identity (:8081)"]
    COMM -->|"Internal gRPC (:9093) + Bearer JWT + traceparent<br/>CheckAvailability / Reserve / Consume / Release"| MAT["materials (Swift :9093)"]

    NATS["NATS JetStream"] -- "FORGE_SMITHS (DeliverAll)<br/>smith_projections + processed_events" --> COMM
    NATS -- "FORGE_MATERIALS (released/expired)<br/>processed_events" --> COMM
    COMM -- "Transactional Outbox → FORGE_COMMISSIONS<br/>(forge.commissions.v1.*)" --> NATS
    COMM -. "Poison / max_deliver → FORGE_DLQ" .-> NATS
```

### Key Architectural Highlights
- **First live cross-service internal gRPC call:** Exercises `rivendell-forge-materials`'s `grpc-swift-2` `:9093` server AND its Slice 6 `GRPCTracingInterceptor` end-to-end (producing a single Grafana Tempo trace across `gateway` → `commissions` HTTP → `commissions` `otelgrpc` client → `materials` gRPC server → `materials` outbox → NATS!).
- **Zero-backfill read-model hydration:** Subscribing `commissions-smiths-projection` to `FORGE_SMITHS` with `DeliverPolicy: DeliverAll` automatically replays existing smiths on first boot (deduplicated via `processed_events`), requiring zero backfill endpoints on `smiths`.
- **Strict Hexagonal Isolation ([ADR 0005](../docs/adr/0005-service-internal-architecture.md)):** `internal/domain/` and `internal/app/` contain **zero** `grpc`, `protobuf`, `pgx`, `nats`, or `otel` SDK imports.

---

## 3. Domain Model & Commission State Machine

### 3.1 State Transitions

```mermaid
stateDiagram-v2
    [*] --> submitted: POST /v1/commissions\n(patron / master_smith / steward)

    submitted --> approved: POST .../approve\n(master_smith / steward)\ngRPC ReserveMaterials
    submitted --> cancelled: POST .../cancel\n(owning patron / master_smith / steward)

    approved --> in_progress: POST .../start\n(assigned smith / master_smith / steward)\ngRPC ConsumeReservation
    approved --> materials_expired: NATS forge.materials.v1.released\n(expired=true)
    approved --> cancelled: POST .../cancel\n(master_smith / steward)\ngRPC ReleaseReservation

    materials_expired --> approved: POST .../approve (re-reserve)\n(master_smith / steward)\ngRPC ReserveMaterials (attempt+1)
    materials_expired --> cancelled: POST .../cancel\n(master_smith / steward)

    in_progress --> completed: POST .../complete\n(assigned smith / master_smith / steward)
    in_progress --> cancelled: POST .../cancel\n(master_smith / steward)\n(materials already consumed)

    completed --> [*]
    cancelled --> [*]
```

### 3.2 Reservation Idempotency & Expiry Handling
- **Deterministic key with attempt counter:** `materials` enforces `UNIQUE(reservation_key)` across all rows (including `expired` rows). Therefore, `commissions` stores `reservation_attempt INT NOT NULL DEFAULT 0` and computes:
  - `reservation_key = "commission:<commission_id>:v<attempt>"`
  - On first approval (`submitted → approved`): increments `attempt` to `1` (`commission:<id>:v1`).
  - On retry after transient DB failure: uses the same pending `reservation_key` so `materials` returns `already_existed = true` without double-reserving.
  - On re-approval after expiry (`materials_expired → approved`): increments `attempt` to `2` (`commission:<id>:v2`), cleanly creating a fresh reservation without colliding with the expired key in `materials`.
- **Zero-material commissions:** Commissions with an empty `required_materials` list (e.g., pure restoration/re-etching) skip `ReserveMaterials` / `ConsumeReservation` / `ReleaseReservation` cleanly (`reservation_status = 'none'`).
- **Crash / rollback safety:** If `ReserveMaterials` succeeds over gRPC but the subsequent local Postgres transaction fails unexpectedly, the application service logs the failure and makes a best-effort compensating `ReleaseReservation` call (or relies on idempotent retry / TTL expiry).
- **Smith assignment rules:**
  - `POST /v1/commissions/{id}/assign` (`master_smith` / `steward`) is permitted in `submitted`, `approved`, or `materials_expired` (allowing queuing or reassignment before forging begins).
  - Validates `assigned_smith_id` against local `smith_projections` (`active == true`); rejects unknown or deactivated smiths with `422 Unprocessable Entity` / `409 Conflict`.
  - Starting forging (`POST /v1/commissions/{id}/start`) requires `status == 'approved'` AND `assigned_smith_id IS NOT NULL`.
  - If `SmithDeactivated` arrives from `FORGE_SMITHS`, `smith_projections.active` flips to `false` (and unstarted commissions assigned to that smith are flagged or unassigned via a clear domain rule to lock before Wave 0).

### 3.3 Core Commission Aggregate Fields
- `id` (`UUID`), `patron_id` (`UUID`), `title` (`TEXT`), `description` (`TEXT`)
- `item_category` (`blades` | `armor` | `mithril_work` | `runesmithing` | `jewelry` | `archery_fletching` | `restoration` — mirrors `forge.smiths.v1.Specialty` for skill matching!)
- `priority` (`standard` | `urgent` | `royal`)
- `status` (`submitted` | `approved` | `materials_expired` | `in_progress` | `completed` | `cancelled`)
- `required_materials`: list of `{ material_id (UUID), quantity (INT64 > 0) }`
- `assigned_smith_id` (`UUID`, nullable)
- `reservation_id` (`UUID`, nullable), `reservation_key` (`TEXT`), `reservation_attempt` (`INT`), `reservation_status` (`none` | `reserved` | `consumed` | `released` | `expired`), `reservation_expires_at` (`TIMESTAMPTZ`, nullable)
- **Treasury / Quote hooks (Slice 10 ready):** `quoted_amount` (`BIGINT`, nullable — integer minor/coin units, e.g., silver pieces), `quoted_currency` (`TEXT`, default `'silver_pieces'`), `quoted_at` (`TIMESTAMPTZ`, nullable)
- Audit fields: `approved_by`, `approved_at`, `started_at`, `completed_at`, `cancelled_at`, `cancellation_reason`, `completion_notes`, `created_by`, `created_at`, `updated_at`

---

## 4. Database Schema (`commissions` Postgres Schema)

Embedded `goose` migrations under `internal/adapter/postgres/migrations/`:
1. **`00001_init_commissions.sql`:**
   - `commissions.commissions` (aggregate table with CHECK constraints on `status`, `priority`, `item_category`, `reservation_status`, `quoted_amount >= 0`, indexes on `status`, `patron_id`, `assigned_smith_id`, `reservation_id`)
   - `commissions.commission_materials` (`commission_id` FK ON DELETE CASCADE, `material_id` UUID, `quantity BIGINT CHECK (quantity > 0)`, PK `(commission_id, material_id)`)
   - `commissions.smith_projections` (`identity_id UUID PK`, `display_name TEXT`, `rank TEXT`, `availability TEXT`, `specialties TEXT[]`, `bio TEXT`, `active BOOLEAN NOT NULL DEFAULT TRUE`, `updated_at TIMESTAMPTZ`)
   - `commissions.processed_events` (`event_id UUID PK`, `subject TEXT NOT NULL`, `processed_at TIMESTAMPTZ NOT NULL DEFAULT NOW()`)
   - `commissions.outbox_events` (same standard Transactional Outbox schema + Slice 6 `traceparent TEXT NOT NULL DEFAULT ''` and `tracestate TEXT NOT NULL DEFAULT ''` from day one)

---

## 5. Contracts to Freeze in Wave 0 (`rivendell-forge-docs`)

### 5.1 REST API (`openapi/commissions-v1.yaml`, Go `:8084`, Caddy `/v1/commissions*`)

| Method & Path | RBAC | Behavior |
| --- | --- | --- |
| `GET /healthz`, `GET /readyz` | Public | Liveness & Postgres/NATS readiness probes (excluded from OTel spans) |
| `POST /v1/commissions` | `patron`, `master_smith`, `steward` | Submit a new commission (`patron` forced to `patron_id = jwt.sub`; staff may specify `patron_id`). Status starts `submitted`. |
| `GET /v1/commissions` | Any authenticated role | List commissions (`status`, `assigned_smith_id`, `patron_id`, `item_category`, `priority`, `limit`, `offset`). `patron` is automatically scoped to own `patron_id`. |
| `GET /v1/commissions/{commission_id}` | Staff (any) / `patron` (own) | Fetch commission details, required materials, reservation status, quote, and projected assigned smith summary. |
| `GET /v1/commissions/smiths` | `steward`, `master_smith`, `smith` | List local `smith_projections` (`active`, `availability`, `specialty`, `rank`) for skill-matched assignment without cross-service HTTP hops. |
| `POST /v1/commissions/{commission_id}/check-materials` | `steward`, `master_smith`, `smith` | Read-only gRPC `CheckAvailability` against `materials:9093` for the commission's (or proposed) material list. |
| `POST /v1/commissions/{commission_id}/approve` | `master_smith`, `steward` | Confirm `required_materials`, optional `quoted_amount`/`quoted_currency`, optional `reservation_ttl_seconds`, optional `assigned_smith_id`; calls gRPC `ReserveMaterials`; transitions `submitted`/`materials_expired` → `approved`. |
| `POST /v1/commissions/{commission_id}/assign` | `master_smith`, `steward` | Assign or reassign an active smith from `smith_projections` (allowed before `in_progress`). |
| `POST /v1/commissions/{commission_id}/start` | Assigned `smith`, `master_smith`, `steward` | Calls gRPC `ConsumeReservation`; transitions `approved` → `in_progress`. |
| `POST /v1/commissions/{commission_id}/complete` | Assigned `smith`, `master_smith`, `steward` | Records optional `completion_notes`; transitions `in_progress` → `completed`. |
| `POST /v1/commissions/{commission_id}/cancel` | Own `patron` (`submitted` only) / `master_smith`, `steward` | Calls gRPC `ReleaseReservation` if `reservation_status == 'reserved'`; transitions to `cancelled` with `reason`. |

### 5.2 Async Events (`proto/forge/commissions/v1/events.proto`, Stream `FORGE_COMMISSIONS`)

All events embed `forge.common.v1.EventMetadata` (`event_id`, `occurred_at`, `correlation_id`, `causation_id`, `producer = "rivendell-forge-commissions"`, `schema_version = 1`):

| Subject | Protobuf Message | Key Consumers (Current & Future) |
| --- | --- | --- |
| `forge.commissions.v1.submitted` | `CommissionSubmitted` | Audit / future `lorekeeper` (Slice 14) |
| `forge.commissions.v1.quoted` | `CommissionQuoted` | Future `treasury` (Slice 10 — auto-create invoice/deposit schedule) |
| `forge.commissions.v1.approved` | `CommissionApproved` | Future `treasury` / `workshop` |
| `forge.commissions.v1.assigned` | `CommissionAssigned` | Audit / future notifications |
| `forge.commissions.v1.started` | `CommissionStarted` | Audit / future `workshop` |
| `forge.commissions.v1.completed` | `CommissionCompleted` | Future `treasury` (final balance due) / portal tracking |
| `forge.commissions.v1.cancelled` | `CommissionCancelled` | Future `treasury` (refund/void invoice) |
| `forge.commissions.v1.materials_expired` | `CommissionMaterialsExpired` | Staff alerts / audit |

### 5.3 Spec & Bruno Collection
- `rivendell-forge-docs/specs/008-commissions-service.md` — full specification and acceptance criteria.
- `rivendell-forge-docs/bruno/commissions-v1/` — end-to-end Bruno walkthrough (`login` → `list materials` → `submit` → `check-materials` → `approve` → `assign` → `start` → `complete` + `cancel` & `expired` scenarios).

---

## 6. Configuration, OpenBao Secrets & Observability (Day-One Parity)

### 6.1 `config/default.yaml` (`rivendell-forge-commissions`)
```yaml
server:
  port: 8084
  read_timeout: 15s
  write_timeout: 15s
  idle_timeout: 60s
  shutdown_timeout: 15s
database:
  host: localhost
  port: 5432
  name: rivendell_forge
  user: commissions_user
  sslmode: disable
  max_connections: 10
nats:
  url: nats://localhost:4222
  commissions_stream: FORGE_COMMISSIONS
  smiths_stream: FORGE_SMITHS
  materials_stream: FORGE_MATERIALS
  dlq_stream: FORGE_DLQ
  smiths_consumer: commissions-smiths-projection
  materials_consumer: commissions-materials-sync
  max_deliver: 5
  nak_delay: 2s
outbox:
  poll_interval: 250ms
  batch_size: 50
  publish_timeout: 5s
  base_backoff: 1s
  max_backoff: 60s
auth:
  jwks_url: http://localhost:8081/.well-known/jwks.json
  jwks_cache_ttl: 5m
  jwks_min_refresh_interval: 15s
  jwks_http_timeout: 5s
  jwt_issuer: rivendell-forge-identity
  jwt_audience: rivendell-forge
  jwt_leeway: 30s
materials_grpc:
  address: localhost:9093
  timeout: 5s
logging:
  level: info
  dir: ""
observability:
  service_name: rivendell-forge-commissions
  otlp_endpoint: ""
  sampler: parentbased_always_on
  sampler_arg: 1.0
```
- **Layer 3 env overrides:** Standard `SERVER_PORT`, `DATABASE_URL`/`DATABASE_*`, `NATS_URL`, `JWKS_URL`, `MATERIALS_GRPC_ADDR`, `MATERIALS_GRPC_TIMEOUT`, `LOG_LEVEL`, `LOG_DIR`, `OTEL_SERVICE_NAME`, `OTEL_EXPORTER_OTLP_ENDPOINT`, `OTEL_TRACES_SAMPLER`, `OTEL_TRACES_SAMPLER_ARG`.
- **Layer 4 `*_FILE` secret:** `DATABASE_PASSWORD_FILE` (fail-fast if missing, zero hardcoded dev passwords).
- **OpenBao & Compose (`rivendell-forge-docs/infra/`):**
  - `infra/openbao/policies/commissions.hcl` + `infra/openbao/agent/commissions.hcl` + seed `secret/forge/commissions` in `infra/openbao/init.sh`.
  - Named `tmpfs` volume `secrets_commissions` (held `:ro` on `openbao`), `infra/config/commissions.yaml`, `commissions_user` + `commissions` schema in `infra/postgres/init/01-init-schemas.sh` and `infra/compose.test.yml`, `commissions` service in `infra/compose.yml`, `/v1/commissions*` + `/health/commissions` in `infra/caddy/Caddyfile`, and volume cleanup in `infra/down.sh --reset`.
- **OpenTelemetry (`internal/observability/`):**
  - Mirrors `rivendell-forge-identity`'s proven Slice 6.2 implementation (`otel v1.48.0`, `otlptracehttp`, `otlploghttp`, `otelslog` + `MultiHandler`, `TraceLogHandler` JSONL `trace_id`/`span_id`), PLUS **`otelgrpc.NewClientHandler()`** on the `materials` gRPC client and **`CONSUMER` `child-of` spans** on both JetStream consumers (`FORGE_SMITHS` and `FORGE_MATERIALS`).

---

## 7. Service Architecture (`rivendell-forge-commissions`, Go)

Following [ADR 0005](../docs/adr/0005-service-internal-architecture.md) and [ADR 0006](../docs/adr/0006-go-service-stack-and-testing.md) with a hard **≤ 350 LOC per file** ceiling and **≥ 80% statement coverage** from day one:

```text
rivendell-forge-commissions/
├── cmd/commissions/
│   ├── main.go                     # Wiring, signal handling, graceful shutdown
│   ├── healthcheck.go              # Secret-free --healthcheck probe
│   └── daily_log.go                # Daily UTC JSONL writer (LOG_DIR)
├── config/default.yaml
├── internal/
│   ├── config/                     # schema.go, loader.go, env.go, validate.go + tests
│   ├── domain/                     # Pure Go: Commission, Status, transitions, errors, events (ZERO external imports)
│   ├── app/                        # Ports (ports.go), CommissionService (split by SRP: submit/query, lifecycle, sync), SmithProjectionService, MaterialsExpiryService
│   ├── observability/              # tracer.go, logs.go, propagation.go, log_handler.go
│   ├── gen/forge/...               # buf generate output (common/v1, materials/v1, smiths/v1, commissions/v1)
│   ├── adapter/
│   │   ├── auth/                   # Ed25519 JWKS verifier + rate-limited refresh-on-InvalidSignature
│   │   ├── materialsgrpc/          # google.golang.org/grpc + otelgrpc client implementing app.MaterialsClient
│   │   ├── http/                   # server.go, dto.go, middleware.go, tracing.go, handlers_read.go, handlers_write.go
│   │   ├── postgres/               # migrations/, queries/, sqlcgen/, unit_of_work.go, commissions_repo.go, smiths_repo.go, outbox_repo.go, outbox_relay.go
│   │   └── nats/                   # publisher.go, codec.go, consumer_smiths.go, consumer_materials.go, dlq.go
│   └── integration/                # //go:build integration — Vault-free & LGTM-free tests against compose.test.yml + in-process fake/real MaterialsService gRPC server
├── Containerfile                   # Multi-stage static Go → gcr.io/distroless/static-debian12:nonroot
├── Makefile                        # gen-proto, gen-sqlc, vet, test, coverage, test-integration, build-image
├── sqlc.yaml                       # emit_interface: true
└── AGENTS.md / README.md
```

---

## 8. Staff Commissions UI (MFE Remote + `rivendell-forge-web` App Shell)

Built natively as a **Microfrontend remote** (following the Slice 7 MFE repo/contract blueprint locked at Slice 7.0 — e.g., `mf-commerce` or `mf-commissions`) so zero monolithic SPA extraction is needed later:
- Generate OpenAPI TypeScript types (`make gen-api`) for `commissions.d.ts` from `openapi/commissions-v1.yaml` and wire a typed `commissionsClient` via the Host Shell SDK's shared auth/single-flight refresh middleware (`forge_shell/api-auth`).
- Wire `/commissions` remote route, navigation item, and live **Commissions (Go)** health dot (`/health/commissions`) in `rivendell-forge-web` App Shell (`Layout.tsx` / `WorkbenchPage.tsx`) + `/mf/<remote>/*` route in `infra/caddy/Caddyfile` & `infra/compose.yml`.
- Build modular SRP components inside the remote (all ≤ 350 LOC):
  - `constants.ts` (status/priority/category Twilight Forge badges & labels)
  - `CommissionFilters.tsx` (status, category, priority filters)
  - `CommissionCard.tsx` (status badge, quote summary, reservation pill, assigned smith)
  - `SubmitCommissionModal.tsx` (title, description, category, priority, dynamic material-requirement rows populated from `GET /v1/materials`)
  - `ApproveCommissionModal.tsx` (live `check-materials` availability preview, final material quantities, quote amount/currency, optional reservation TTL, optional initial smith assignment)
  - `CommissionDetailDrawer.tsx` (full timeline/metadata, role-gated action buttons: Approve / Re-reserve, Assign Smith from `/v1/commissions/smiths`, Start Forging, Complete with notes, Cancel with reason)
  - `commissions.test.tsx` (Vitest + RTL covering role gating, approve/check-materials flow, assign/start/complete/cancel actions, maintaining ≥ 80% line coverage).

---

## 9. Multi-Wave Execution Plan (When Ready to Implement)

```mermaid
flowchart TD
    W0["Wave 0 — Contract Freeze & Repo Bootstrap<br/>1. Spec 008 + openapi/commissions-v1.yaml + proto/forge/commissions/v1/events.proto + bruno/commissions-v1/<br/>2. Create SHA-256 repo rivendell-forge-commissions (and MFE remote repo if polyrepo)"]

    subgraph W1["Wave 1 — 3-Way Parallel Implementation (Zero File Overlap)"]
        direction LR
        S1["Stream A: rivendell-forge-docs/infra/<br/>OpenBao + Postgres init + compose + Caddy"]
        S2["Stream B: rivendell-forge-commissions (Go)<br/>Hexagonal service + gRPC client + OTel + unit tests + make coverage"]
        S3["Stream C: Commissions MFE Remote + App Shell<br/>gen-api + /commissions MFE + health dot + Vitest + make coverage"]
    end

    W2["Wave 2 — Serial Integration Gate<br/>1. Cross-repo SOLID/contract audit<br/>2. make test-integration (identity → smiths → materials → commissions)<br/>3. Commissions MFE + App Shell typecheck + lint + coverage"]

    W3["Wave 3 — Full-Stack E2E & Observability Verification<br/>1. infra/up.sh --observability --reset (builds commissions + web + MFE)<br/>2. Verify live Go otelgrpc → Swift GRPCTracingInterceptor (:9093) trace in Tempo<br/>3. Verify FORGE_SMITHS projection, Reserve → Consume → Complete, Cancel → Release, TTL expiry → materials_expired<br/>4. Verify default infra/up.sh --no-build no-op mode"]

    W4["Wave 4 — Docs Closeout & User Git Approval Gate<br/>Update Spec 008, roadmap, retrospectives, per-repo work-log.md<br/>Pause for user review before plan cleanup & commit/push"]

    W0 --> W1
    S1 --> W2
    S2 --> W2
    S3 --> W2
    W2 --> W3
    W3 --> W4
```

### Shared-Resource Lock Rules
- **`infra/compose.test.yml`** (`postgres-test:5433`, `nats-test:4223`): Coordinator only in Wave 2 (serial execution).
- **Full OCI builds (`infra/up.sh` / `podman-compose --build`)**: Coordinator only in Wave 3.
- **Per-repo plans:** Save repo-specific file-level implementation plans in `rivendell-forge-commissions/dev/slice-8-commissions-plan.md` and the Commissions MFE / App Shell UI plan (`rivendell-forge-web/dev/slice-8-commissions-ui-plan.md`, to be moved/aligned to the remote repo once Slice 7 locks the MFE topology) before Wave 1 coding begins.

---

## 10. Minor Details to Confirm Before Wave 0

1. **GitHub repository creation:** *(Done — `rojoherrero/rivendell-forge-commissions` created with SHA-256 object format and cloned locally with initial `AGENTS.md`, `README.md`, `dev/slice-8-commissions-plan.md`, and `dev/work-log.md`.)*
2. **Deactivated assigned smith behavior:** When `SmithDeactivated` arrives from `FORGE_SMITHS` for a smith assigned to an unstarted (`submitted`/`approved`) commission, should `commissions` **keep `assigned_smith_id` with an `assigned_smith_active = false` warning badge** in the UI (so `master_smith` sees who was assigned and reassigns intentionally), or **automatically unassign (`assigned_smith_id = NULL`)**?
3. **Default reservation TTL:** Should `POST /v1/commissions/{id}/approve` default `reservation_ttl_seconds` to **`0` (non-expiring)** unless staff enters a TTL (e.g., `3600` or `30` for testing expiry), or set a non-zero default (e.g., `86400` = 24h)?
