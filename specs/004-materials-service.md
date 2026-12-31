# Slice 3 / Slice 12 Spec — Materials Service (`rivendell-forge-materials`, Rust)

> [!NOTE]
> **Slice 12 Rust Rewrite (Complete — 2026-12-31):** Per [ADR 0015](../adr/0015-consolidate-backend-to-go-and-rust.md), `rivendell-forge-materials` was rewritten in-place from Swift 6 (`Hummingbird 2` / `grpc-swift-2` / `postgres-nio`) to **Rust** (`tokio` + `axum` + `tonic` + `sqlx` + `async-nats` + `prost` + pure-Rust OTel `0.33`), retiring Swift completely while preserving 100% REST/gRPC/Postgres/NATS/Config/OTel parity with zero changes to `commissions`, `gateway`, `mf-inventory`, or `web`.

> **Status:** Implemented *(Origin: Slice 3 Part 2; Rust rewrite: Slice 12, [Epic #4](https://github.com/rojoherrero/rivendell-forge-docs/issues/4))*  
> **Depends on:** [ADR 0004](../adr/0004-local-infra-and-messaging-reliability.md), [ADR 0005](../adr/0005-service-internal-architecture.md), [ADR 0007](../adr/0007-rust-service-stack-and-testing.md), [ADR 0008](../adr/0008-internal-grpc-boundary.md), [ADR 0011](../adr/0011-config-and-secrets-vault.md), [ADR 0012](../adr/0012-opentelemetry-and-distributed-observability.md), [ADR 0015](../adr/0015-consolidate-backend-to-go-and-rust.md), [ADR 0017](../adr/0017-environment-scoped-boot-modes.md).

## 1. Purpose & Bounded Context

`rivendell-forge-materials` owns the **scarce raw-material inventory ledger** for The Forge of Rivendell (mithril, star-iron, mallorn timber, elven silver, moonstone, ithildin) and provides **atomic, deadlock-safe stock reservations** over internal **gRPC** (`forge.materials.v1.MaterialsService` via `tonic` `:9093`), alongside a **REST/JSON** management API (`/v1/materials` via `axum` `:8083`) and **NATS JetStream** domain events (`FORGE_MATERIALS`).

## 2. Data Model (`materials` Postgres Schema)

Managed by idempotent embedded `sqlx::migrate!("./migrations")` SQL files (`0001_init_materials.sql`, `0002_outbox_trace_context.sql`), compatible with both fresh databases and existing Swift-migrated schemas:

- **`materials`:**
  - `id` (`UUID`, PK), `code` (`TEXT`, UNIQUE, lowercase slug e.g. `mithril_ingot`), `name` (`TEXT`), `category` (`metal` | `wood` | `gem` | `reagent`), `unit` (`ingot` | `bar` | `plank` | `gram` | `shard`), `rarity` (`common` | `rare` | `legendary`), `available_qty` (`BIGINT >= 0`), `reserved_qty` (`BIGINT >= 0`), `low_stock_threshold` (`BIGINT >= 0`), `notes` (`TEXT`), `created_at`, `updated_at`.
- **`reservations`:**
  - `id` (`UUID`, PK), `reservation_key` (`TEXT`, UNIQUE — caller idempotency key e.g. `commission:<uuid>`), `commission_id` (`TEXT`), `status` (`reserved` | `consumed` | `released` | `expired`), `expires_at` (`TIMESTAMPTZ`, nullable), `reason` (`TEXT`), `created_by` (`UUID`), `created_at`, `updated_at`, `resolved_at` (`TIMESTAMPTZ`, nullable).
- **`reservation_items`:**
  - `reservation_id` (`UUID`, FK → `reservations.id` ON DELETE CASCADE), `material_id` (`UUID`, FK → `materials.id`), `quantity` (`BIGINT > 0`), PK `(reservation_id, material_id)`.
- **`stock_movements` (append-only audit ledger):**
  - `id` (`BIGSERIAL`, PK), `material_id` (`UUID`, FK → `materials.id`), `movement_type` (`restock` | `adjustment` | `reserve` | `release` | `consume` | `expire`), `delta_available` (`BIGINT`), `delta_reserved` (`BIGINT`), `reservation_id` (`UUID`, nullable), `actor_id` (`UUID`, nullable), `reason` (`TEXT`), `created_at` (`TIMESTAMPTZ`).
- **`outbox_events`:** Same Transactional Outbox schema as `identity`, `smiths`, and `commissions` (`FOR UPDATE SKIP LOCKED` background relay, including `traceparent`/`tracestate` W3C columns from `0002_outbox_trace_context.sql`).

## 3. REST Endpoints (`openapi/materials-v1.yaml`, Axum `:8083`)

| Method & Path | RBAC | Behavior |
| --- | --- | --- |
| `GET /healthz`, `GET /readyz` | Public | Liveness & Postgres/NATS readiness probes (excluded from OTel spans) |
| `GET /v1/materials` | Any authenticated role | List materials (`category`, `rarity`, `low_stock`, `limit`, `offset`) |
| `POST /v1/materials` | `steward`, `master_smith` | Create a new material (initial `initial_qty` writes initial `restock` movement if `> 0`) |
| `GET /v1/materials/{material_id}` | Any authenticated role | Fetch material details |
| `PATCH /v1/materials/{material_id}` | `steward`, `master_smith` | Update metadata (`name`, `rarity`, `low_stock_threshold`, `notes`) |
| `POST /v1/materials/{material_id}/adjustments` | `steward`, `master_smith` | Record a `restock` (`delta > 0`) or `adjustment` (`delta != 0`, rejecting `available_qty + delta < 0` with `409 Conflict`) |
| `GET /v1/materials/{material_id}/movements` | `steward`, `master_smith`, `smith` | Paginated append-only stock movement audit log (newest first) |
| `GET /v1/materials/reservations` | `steward`, `master_smith`, `smith` | List reservations (`status`, `commission_id`, `limit`, `offset`) |

## 4. Internal gRPC API (`proto/forge/materials/v1/service.proto`, Tonic `:9093`)

All RPCs validate the forwarded `authorization: Bearer <jwt>` metadata header via cached Ed25519 JWKS (`UNAUTHENTICATED` if missing/invalid, `PERMISSION_DENIED` if caller lacks `steward`, `master_smith`, or `smith`), extract incoming W3C `traceparent`/`tracestate` metadata into `SERVER` spans (`forge.materials.v1.MaterialsService/<Method>`), and propagate `x-request-id` into logs and `EventMetadata.correlation_id`.

- `CheckAvailability(CheckAvailabilityRequest)` → checks each requested `(material_id, quantity)` without mutating state.
- `ReserveMaterials(ReserveMaterialsRequest)`:
  - Idempotent on `reservation_key`: if an existing reservation with the same `reservation_key` exists, returns it without double-reserving (`SQLSTATE 23505` mapped cleanly to `DomainError::Conflict` / idempotent lookup).
  - Locks all referenced `materials` rows in ascending `id` order (`SELECT ... FOR UPDATE`) to prevent deadlocks.
  - All-or-nothing: if any material is missing (`NOT_FOUND`) or has `available_qty < quantity` (`FAILED_PRECONDITION`), aborts the transaction cleanly.
  - Moves `quantity` from `available_qty` → `reserved_qty`, writes `reservations` + `reservation_items` + `stock_movements`, enqueues `MaterialsReserved` (and `LowStockDetected` for any material crossing at/below `low_stock_threshold`).
- `ConsumeReservation(ConsumeReservationRequest)` — transitions `reserved` → `consumed` (idempotent if already `consumed`, `FAILED_PRECONDITION` if `released`/`expired`), deducts `reserved_qty`, writes `consume` movements, enqueues `MaterialsConsumed`.
- `ReleaseReservation(ReleaseReservationRequest)` — transitions `reserved` → `released` (idempotent if already `released`, `FAILED_PRECONDITION` if `consumed`/`expired`), returns `reserved_qty` → `available_qty`, writes `release` movements, enqueues `MaterialsReleased`.
- `GetReservation(GetReservationRequest)` — fetches reservation and its items by `reservation_id` or `reservation_key`.

## 5. Background Workers & Runtime Operations (`tokio` Graceful Shutdown)

- **Outbox Relay (`OutboxRelay`):** Polls `outbox_events` (`FOR UPDATE SKIP LOCKED`, `250ms` fallback + post-commit `tokio::sync::Notify` wakeup), short-circuits batches on failure/timeout with exponential backoff, commits mid-batch shutdowns safely, and publishes to NATS JetStream stream `FORGE_MATERIALS` (`forge.materials.v1.>`) with `PRODUCER` OTel spans and W3C headers.
- **Reservation TTL Sweeper (`ReservationSweeper`):** Polls every `5s` (configurable) draining overdue chunks of `reservations WHERE status = 'reserved' AND expires_at IS NOT NULL AND expires_at <= NOW() FOR UPDATE SKIP LOCKED`, returning `reserved_qty` → `available_qty`, setting `status = 'expired'`, writing `expire` movements, and enqueuing `MaterialsReleased` (`expired = true`, `reason = "reservation_expired"`).
- **Config, Secrets & Packaging:** Layered `config/default.yaml` (baked at `/etc/forge/default.yaml`) + `CONFIG_FILE` overlay + env vars + `DATABASE_PASSWORD_FILE` (`secrets_materials` `0400` in `--prod` mode; `make run-local` for native `--deps-only` dev per ADR 0017), pure-Rust OTel `0.33` OTLP/HTTP (silent no-op when unset), `--healthcheck` loopback self-probe, and static `musl` binary in `gcr.io/distroless/static-debian12:nonroot` (~10.8 MB).

## 6. Dev Starter Catalog (`SEED_DEFAULT_MATERIALS=true`)

When `SEED_DEFAULT_MATERIALS=true` and `materials` table is empty on startup, seeds 6 Middle-earth materials:
1. `mithril_ingot` — Mithril Ingot (`metal`, `ingot`, `legendary`, qty `12`, threshold `5`)
2. `star_iron_bar` — Star-Iron Bar (`metal`, `bar`, `rare`, qty `30`, threshold `10`)
3. `elven_silver` — Elven Silver (`metal`, `ingot`, `rare`, qty `45`, threshold `15`)
4. `mallorn_timber` — Mallorn Timber (`wood`, `plank`, `rare`, qty `24`, threshold `8`)
5. `noldorin_moonstone` — Noldorin Moonstone (`gem`, `shard`, `legendary`, qty `6`, threshold `8` — starts low-stock to showcase UI alert!)
6. `ithildin_dust` — Ithildin Dust (`reagent`, `gram`, `rare`, qty `80`, threshold `20`)

## 7. Acceptance Criteria

- [x] `proto/forge/materials/v1/{service,events}.proto` pass `buf lint` with zero warnings and generate Prost/Tonic Rust stubs (`make gen-proto`).
- [x] `rivendell-forge-materials` (Rust) passes `make fmt`, `make lint` (`clippy --all-targets -- -D warnings`), `make test` (87 unit tests), `make coverage` (`92.2%` >= 85%), `make mutants` (`91.7%` >= 85%, 0 timeouts), `make mutants-diff`, and `make test-integration` against ephemeral `infra/compose.test.yml` Postgres + NATS.
- [x] Multi-stage static `musl` `Containerfile` builds a minimal non-root `distroless/static-debian12:nonroot` image (~10.8 MB) running cleanly in `infra/compose.yml` (`--prod --observability` with OpenBao `secrets_materials` and default `--local` no-op mode) plus native `make run-local`.
- [x] Zero changes required to `commissions`, `gateway`, `mf-inventory`, or `web`; live full-stack E2E proves REST CRUD/adjustments, Go `commissions` → Rust `materials` gRPC `:9093` (`CheckAvailability`, `ReserveMaterials`, `ConsumeReservation`, `ReleaseReservation`), TTL expiry → `FORGE_MATERIALS` → `commissions` `materials_expired` → re-approve v2, and unified Tempo/Loki OTLP observability.
