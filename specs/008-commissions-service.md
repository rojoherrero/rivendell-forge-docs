# Slice 8 Spec — Commissions Service (`rivendell-forge-commissions`, Go)

> [!NOTE]
> **Post-Slice 8 Updates:** In Slice 9 ([Spec 009](009-edge-gateway-bff.md)), edge routing migrated from Caddy to Rust `rivendell-forge-gateway` (`:8080`). Per [ADR 0016](../docs/adr/0016-standardize-mfes-on-react-retire-wasm-crud.md), the Go+WASM `rivendell-forge-mf-commerce` remote is **frozen** and scheduled for an in-place React 19/TS rewrite in **Slice 15**.

> **Status:** Implemented (Slice 8.1 Backend Verified 2026-12-24; Slice 8.2 Go+WASM MFE Verified 2026-12-25)  
> **Depends on:** [ADR 0003](../docs/adr/0003-auth-and-workforce-boundary.md), [ADR 0004](../docs/adr/0004-local-infra-and-messaging-reliability.md), [ADR 0005](../docs/adr/0005-service-internal-architecture.md), [ADR 0006](../docs/adr/0006-go-service-stack-and-testing.md), [ADR 0008](../docs/adr/0008-internal-grpc-boundary.md), [ADR 0009](../docs/adr/0009-web-ui-and-gateway-baseline.md), [ADR 0011](../docs/adr/0011-config-and-secrets-vault.md), [ADR 0012](../docs/adr/0012-opentelemetry-and-distributed-observability.md).

---

## 1. Purpose & Bounded Context

`rivendell-forge-commissions` owns **patron commission intake, staff review/quoting, atomic scarce-material reservation orchestration, local smith assignment coordination, and commission lifecycle tracking** for The Forge of Rivendell.

It is the first service to call `rivendell-forge-materials` synchronously over **internal gRPC (`:9093`)** (`forge.materials.v1.MaterialsService`), while remaining decoupled from `rivendell-forge-smiths` via a local event-driven **read-model projection** fed by `FORGE_SMITHS`.

## 2. Non-Goals

- Patron self-registration and the dedicated customer portal (`rivendell-forge-portal`, Slice 16).
- Invoice collection, payment processing, and refunds (`treasury`, Slice 17 — Slice 8 includes optional `quoted_amount`/`quoted_currency` fields and `CommissionQuoted` events as clean hooks).
- Modifying `rivendell-forge-smiths` (bi-directional availability auto-toggling is out of scope for Slice 8).
- Local contract mocking infrastructure (`--profile mock`, kept in Icebox).

---

## 3. Data Model (`commissions` Postgres Schema)

- **`commissions`:**
  - `id` (`UUID`, PK), `patron_id` (`UUID`, NOT NULL), `title` (`TEXT`), `description` (`TEXT`), `item_category` (`blades` | `armor` | `mithril_work` | `runesmithing` | `jewelry` | `archery_fletching` | `restoration`), `priority` (`standard` | `urgent` | `royal`), `status` (`submitted` | `approved` | `materials_expired` | `in_progress` | `completed` | `cancelled`).
  - `assigned_smith_id` (`UUID`, nullable).
  - `reservation_id` (`UUID`, nullable), `reservation_key` (`TEXT`, NOT NULL DEFAULT `''`), `reservation_attempt` (`INT`, NOT NULL DEFAULT `0`), `reservation_status` (`none` | `reserved` | `consumed` | `released` | `expired`), `reservation_expires_at` (`TIMESTAMPTZ`, nullable).
  - Quote hooks (Slice 17 ready): `quoted_amount` (`BIGINT`, nullable, `>= 0`), `quoted_currency` (`TEXT`, NOT NULL DEFAULT `'silver_pieces'`), `quoted_at` (`TIMESTAMPTZ`, nullable).
  - Audit timestamps & notes: `approved_by` (`UUID`, nullable), `approved_at`, `started_at`, `completed_at`, `cancelled_at`, `cancellation_reason`, `completion_notes`, `created_by` (`UUID`), `created_at`, `updated_at`.
- **`commission_materials`:**
  - `commission_id` (`UUID`, FK → `commissions.id` ON DELETE CASCADE), `material_id` (`UUID`), `quantity` (`BIGINT > 0`), PK `(commission_id, material_id)`.
- **`smith_projections` (local CQRS read model from `FORGE_SMITHS`):**
  - `identity_id` (`UUID`, PK), `display_name` (`TEXT`), `rank` (`apprentice` | `journeyman` | `master`), `availability` (`available` | `forging` | `resting` | `unavailable`), `specialties` (`TEXT[]`), `bio` (`TEXT`), `active` (`BOOLEAN`, NOT NULL DEFAULT `TRUE`), `updated_at` (`TIMESTAMPTZ`).
- **`processed_events`:** `event_id` (`UUID`, PK), `subject` (`TEXT`), `processed_at` (`TIMESTAMPTZ`).
- **`outbox_events`:** Standard Transactional Outbox table (`FOR UPDATE SKIP LOCKED`) including `traceparent TEXT NOT NULL DEFAULT ''` and `tracestate TEXT NOT NULL DEFAULT ''` (ADR 0012).

---

## 4. State Machine & Material Reservation Semantics

1. **`submitted`:** Created via `POST /v1/commissions`. No material reservation exists (`reservation_status = 'none'`).
2. **`submitted` / `materials_expired` → `approved`:** Triggered by `master_smith` or `steward` via `POST /v1/commissions/{id}/approve`.
   - Increments `reservation_attempt` (`attempt = current + 1`) and builds deterministic `reservation_key = "commission:<commission_id>:v<attempt>"` (ensuring idempotent retries and collision-free re-reservation after TTL expiry).
   - If `required_materials` is non-empty, calls `materials` gRPC **`ReserveMaterials`** synchronously with the forwarded staff Bearer JWT and `x-request-id` (and OTel W3C `traceparent` via `otelgrpc`).
   - `reservation_ttl_seconds` defaults to **`0` (non-expiring)** unless explicitly provided.
   - Atomically saves `status = 'approved'`, reservation metadata, optional quote (`quoted_amount`, `quoted_currency`), and enqueues `CommissionApproved` (+ `CommissionQuoted` if `quoted_amount` is set). If the local DB commit fails after gRPC success, attempts a best-effort compensating `ReleaseReservation`.
3. **`approved` → `materials_expired`:** Triggered asynchronously when `commissions` consumes `forge.materials.v1.released` with `expired == true` matching an active reservation on an `approved` commission. Sets `reservation_status = 'expired'` and enqueues `CommissionMaterialsExpired`.
4. **`approved` → `in_progress`:** Triggered by the assigned `smith`, `master_smith`, or `steward` via `POST /v1/commissions/{id}/start`.
   - Requires `assigned_smith_id IS NOT NULL` AND the projected smith to be `active == true` (when `SmithDeactivated` arrives, `commissions` keeps `assigned_smith_id` and surfaces `assigned_smith_active = false` so staff can intentionally reassign before starting).
   - If `reservation_status == 'reserved'`, calls `materials` gRPC **`ConsumeReservation`** synchronously before committing `status = 'in_progress'`, `reservation_status = 'consumed'`, and enqueuing `CommissionStarted`.
5. **`in_progress` → `completed`:** Triggered by the assigned `smith`, `master_smith`, or `steward` via `POST /v1/commissions/{id}/complete`. Commits `status = 'completed'`, optional `completion_notes`, and enqueues `CommissionCompleted`.
6. **Any non-terminal → `cancelled`:** Triggered via `POST /v1/commissions/{id}/cancel`.
   - Owning `patron` may cancel only while `status == 'submitted'` (no `materials` gRPC call).
   - `master_smith` / `steward` may cancel in `submitted`, `approved`, `materials_expired`, or `in_progress`.
   - If `reservation_status == 'reserved'`, calls `materials` gRPC **`ReleaseReservation`** before committing `status = 'cancelled'`, `reservation_status = 'released'`, and enqueuing `CommissionCancelled`.

---

## 5. REST Endpoints (`openapi/commissions-v1.yaml`, Go `:8084`, Caddy `/v1/commissions*`)

| Method & Path | RBAC | Behavior |
| --- | --- | --- |
| `GET /healthz`, `GET /readyz` | Public | Liveness & Postgres/NATS readiness probes (excluded from OTel spans) |
| `POST /v1/commissions` | `patron`, `master_smith`, `steward` | Submit commission (`patron` always sets `patron_id = jwt.sub`) |
| `GET /v1/commissions` | Any authenticated role | List commissions (`status`, `assigned_smith_id`, `patron_id`, `item_category`, `priority`, `limit`, `offset`); `patron` scoped to own commissions |
| `GET /v1/commissions/{commission_id}` | Staff (any) / `patron` (own) | Fetch commission details, materials, reservation, quote, and assigned smith summary |
| `GET /v1/commissions/smiths` | `steward`, `master_smith`, `smith` | List local `smith_projections` (`active`, `availability`, `specialty`, `rank`) |
| `POST /v1/commissions/{commission_id}/check-materials` | `steward`, `master_smith`, `smith` | Read-only gRPC `CheckAvailability` against `materials:9093` |
| `POST /v1/commissions/{commission_id}/approve` | `master_smith`, `steward` | Confirm materials, optional quote, optional TTL, optional smith; call gRPC `ReserveMaterials`; move to `approved` |
| `POST /v1/commissions/{commission_id}/assign` | `master_smith`, `steward` | Assign or reassign active smith from `smith_projections` (before `in_progress`) |
| `POST /v1/commissions/{commission_id}/start` | Assigned `smith`, `master_smith`, `steward` | Call gRPC `ConsumeReservation`; move to `in_progress` |
| `POST /v1/commissions/{commission_id}/complete` | Assigned `smith`, `master_smith`, `steward` | Complete commission with optional `completion_notes` |
| `POST /v1/commissions/{commission_id}/cancel` | Own `patron` (`submitted`) / `master_smith`, `steward` | Release active reservation (if any) via gRPC `ReleaseReservation`; move to `cancelled` |

---

## 6. NATS JetStream Integration

- **Published stream `FORGE_COMMISSIONS` (`forge.commissions.v1.>`):** via Transactional Outbox (`outbox_events` + `PRODUCER` span + lowercase W3C `traceparent`/`tracestate` headers + `Nats-Msg-Id`):
  - `forge.commissions.v1.submitted` (`CommissionSubmitted`)
  - `forge.commissions.v1.quoted` (`CommissionQuoted`)
  - `forge.commissions.v1.approved` (`CommissionApproved`)
  - `forge.commissions.v1.assigned` (`CommissionAssigned`)
  - `forge.commissions.v1.started` (`CommissionStarted`)
  - `forge.commissions.v1.completed` (`CommissionCompleted`)
  - `forge.commissions.v1.cancelled` (`CommissionCancelled`)
  - `forge.commissions.v1.materials_expired` (`CommissionMaterialsExpired`)
- **Consumed stream `FORGE_SMITHS` (`forge.smiths.v1.>`):** durable consumer `commissions-smiths-projection` (`DeliverAll` for automatic initial hydration) updating `smith_projections` with `processed_events` idempotency, `CONSUMER` `child-of` spans, and `FORGE_DLQ` routing on poison/max-deliver.
- **Consumed stream `FORGE_MATERIALS` (`forge.materials.v1.released`):** durable consumer `commissions-materials-sync` reacting to `expired == true` with `processed_events` idempotency, `CONSUMER` `child-of` spans, and `FORGE_DLQ` routing.

---

## 7. Configuration, Secrets & Observability Baseline

- Typed YAML config (`config/default.yaml` baked to `/etc/forge/default.yaml` + `CONFIG_FILE` overlay → Layer-3 env vars → Layer-4 `DATABASE_PASSWORD_FILE`), zero hardcoded secrets (ADR 0011).
- OpenBao policy, one-shot `bao agent`, isolated `tmpfs` volume `secrets_commissions` (`0400`, UID `65532`), and `commissions` schema/role in `infra/postgres/init/01-init-schemas.sh`.
- OTel v1.48.0 OTLP/HTTP traces (`/v1/traces`) + `otelslog` structured logs (`/v1/logs`) + `otelgrpc.NewClientHandler()` + local daily UTC JSONL logs (`LOG_DIR`) with `trace_id`/`span_id` correlation and silent no-op default mode (ADR 0012).

---

## 8. Acceptance Criteria

- [x] `proto/forge/commissions/v1/events.proto` passes `buf lint` and `openapi/commissions-v1.yaml` + `bruno/commissions-v1/` are frozen in `rivendell-forge-docs`.
- [x] `rivendell-forge-commissions` passes `make vet`, `make test` (`-race`), `make coverage` (**80.1%** statements, all hand-written Go files ≤ 273 LOC, zero infra/OTel imports in `domain/`/`app/`), Vault-free & LGTM-free `make test-integration`, and minimal non-root OCI `make build-image` (26.4 MB).
- [x] `rivendell-forge-docs/infra/` wires OpenBao (`secrets_commissions`), Postgres (`commissions` schema/user), Caddy (`/v1/commissions*`, `/health/commissions`), and Compose cleanly (`compose.yml` + `compose.test.yml`).
- [x] *(Slice 8.2)* Staff Commissions UI (`/commissions` workflow views) is implemented directly as a **Go + WebAssembly** Microfrontend remote (`rivendell-forge-mf-commerce`, **97.3%** statement coverage, ≤ 305 LOC/file, 17.2 MB rootless `static-web-server:3.0.0-beta.6` image) via Slice 7's `ForgeShellBridge` + `<ImperativeRemoteMount>` wired into `rivendell-forge-web` App Shell (**95.93%** lines, 23/23 tests) + live **Commissions (Go)** health dot and verified live on `http://localhost:8080`.
- [x] Full-stack E2E (`infra/up.sh --observability`) verifies:
  - Unified Grafana Tempo trace spanning `rivendell-forge-gateway` → `rivendell-forge-commissions` (HTTP + `otelgrpc` client) → `rivendell-forge-materials` (`GRPCTracingInterceptor` `:9093` + outbox) → NATS JetStream → `commissions` consumer.
  - `FORGE_SMITHS` automatic `smith_projections` hydration, full `submit → approve (Reserve) → assign → start (Consume) → complete` flow, `cancel (Release)` flow, TTL expiry (`materials_expired → re-approve v2`) flow, and deactivated smith warning (`assigned_smith_active: false`, `/start` `409`).
  - Correlated Loki OTLP logs + JSONL `trace_id`/`span_id`, zero `/healthz`/`/readyz` spans, and clean default no-op mode (`infra/up.sh --no-build`).
