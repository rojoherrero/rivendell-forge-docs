# Slice 3 (Part 2) Spec — Materials Service (`rivendell-forge-materials`, Swift)

> [!NOTE]
> **Current Status (Frozen — Maintenance Only):** Per [ADR 0015](../docs/adr/0015-consolidate-backend-to-go-and-rust.md), the Swift 6 implementation of `rivendell-forge-materials` is **frozen (maintenance-only)** and scheduled for an in-place **Rust rewrite in Slice 12** preserving 100% REST/gRPC/Postgres/NATS/OTel parity. The historical Slice 3 spec is preserved below.

> **Status:** Implemented  
> **Depends on:** [ADR 0004](../docs/adr/0004-local-infra-and-messaging-reliability.md), [ADR 0005](../docs/adr/0005-service-internal-architecture.md), [ADR 0008](../docs/adr/0008-internal-grpc-boundary.md), [ADR 0010](../docs/adr/0010-swift-service-stack-and-testing.md).

## 1. Purpose & Bounded Context

`rivendell-forge-materials` owns the **scarce raw-material inventory ledger** for The Forge of Rivendell (mithril, star-iron, mallorn timber, elven silver, moonstone, ithildin) and provides **atomic, deadlock-safe stock reservations** over internal **gRPC** (`forge.materials.v1.MaterialsService`), alongside a **REST/JSON** management API (`/v1/materials`) and **NATS JetStream** domain events (`FORGE_MATERIALS`).

## 2. Data Model (`materials` Postgres Schema)

- **`materials`:**
  - `id` (`UUID`, PK), `code` (`TEXT`, UNIQUE, lowercase slug e.g. `mithril_ingot`), `name` (`TEXT`), `category` (`metal` | `wood` | `gem` | `reagent`), `unit` (`ingot` | `bar` | `plank` | `gram` | `shard`), `rarity` (`common` | `rare` | `legendary`), `available_qty` (`BIGINT >= 0`), `reserved_qty` (`BIGINT >= 0`), `low_stock_threshold` (`BIGINT >= 0`), `notes` (`TEXT`), `created_at`, `updated_at`.
- **`reservations`:**
  - `id` (`UUID`, PK), `reservation_key` (`TEXT`, UNIQUE — caller idempotency key e.g. `commission:<uuid>`), `commission_id` (`TEXT`), `status` (`reserved` | `consumed` | `released` | `expired`), `expires_at` (`TIMESTAMPTZ`, nullable), `reason` (`TEXT`), `created_by` (`UUID`), `created_at`, `updated_at`, `resolved_at` (`TIMESTAMPTZ`, nullable).
- **`reservation_items`:**
  - `reservation_id` (`UUID`, FK → `reservations.id` ON DELETE CASCADE), `material_id` (`UUID`, FK → `materials.id`), `quantity` (`BIGINT > 0`), PK `(reservation_id, material_id)`.
- **`stock_movements` (append-only audit ledger):**
  - `id` (`BIGSERIAL`, PK), `material_id` (`UUID`, FK → `materials.id`), `movement_type` (`restock` | `adjustment` | `reserve` | `release` | `consume` | `expire`), `delta_available` (`BIGINT`), `delta_reserved` (`BIGINT`), `reservation_id` (`UUID`, nullable), `actor_id` (`UUID`, nullable), `reason` (`TEXT`), `created_at` (`TIMESTAMPTZ`).
- **`outbox_events`:** Same Transactional Outbox schema as `identity` and `smiths` (`FOR UPDATE SKIP LOCKED` background relay).

## 3. REST Endpoints (`openapi/materials-v1.yaml`, Hummingbird 2 `:8083`)

| Method & Path | RBAC | Behavior |
| --- | --- | --- |
| `GET /healthz`, `GET /readyz` | Public | Liveness & Postgres/NATS readiness probes |
| `GET /v1/materials` | Any authenticated role | List materials (`category`, `rarity`, `low_stock`, `limit`, `offset`) |
| `POST /v1/materials` | `steward`, `master_smith` | Create a new material (initial `available_qty` writes initial `restock` movement if `> 0`) |
| `GET /v1/materials/{material_id}` | Any authenticated role | Fetch material details |
| `PATCH /v1/materials/{material_id}` | `steward`, `master_smith` | Update metadata (`name`, `rarity`, `low_stock_threshold`, `notes`) |
| `POST /v1/materials/{material_id}/adjustments` | `steward`, `master_smith` | Record a `restock` (`delta > 0`) or `adjustment` (`delta != 0`, rejecting `available_qty + delta < 0` with `409 Conflict`) |
| `GET /v1/materials/{material_id}/movements` | `steward`, `master_smith`, `smith` | Paginated append-only stock movement audit log (newest first) |
| `GET /v1/materials/reservations` | `steward`, `master_smith`, `smith` | List reservations (`status`, `commission_id`, `limit`, `offset`) |

## 4. Internal gRPC API (`proto/forge/materials/v1/service.proto`, `grpc-swift-2` `:9093`)

All RPCs validate the forwarded `authorization: Bearer <jwt>` metadata header via cached Ed25519 JWKS (`UNAUTHENTICATED` if missing/invalid, `PERMISSION_DENIED` if caller lacks `steward`, `master_smith`, or `smith`) and propagate `x-request-id` into logs and `EventMetadata.correlation_id`.

- `CheckAvailability(CheckAvailabilityRequest)` → checks each requested `(material_id, quantity)` without mutating state.
- `ReserveMaterials(ReserveMaterialsRequest)`:
  - Idempotent on `reservation_key`: if an existing reservation with the same `reservation_key` exists, returns it without double-reserving.
  - Locks all referenced `materials` rows in ascending `id` order (`SELECT ... FOR UPDATE`) to prevent deadlocks.
  - All-or-nothing: if any material is missing (`NOT_FOUND`) or has `available_qty < quantity` (`FAILED_PRECONDITION`), aborts the transaction cleanly.
  - Moves `quantity` from `available_qty` → `reserved_qty`, writes `reservations` + `reservation_items` + `stock_movements`, enqueues `MaterialsReserved` (and `LowStockDetected` for any material crossing at/below `low_stock_threshold`).
- `ConsumeReservation(ConsumeReservationRequest)` — transitions `reserved` → `consumed` (idempotent if already `consumed`, `FAILED_PRECONDITION` if `released`/`expired`), deducts `reserved_qty`, writes `consume` movements, enqueues `MaterialsConsumed`.
- `ReleaseReservation(ReleaseReservationRequest)` — transitions `reserved` → `released` (idempotent if already `released`, `FAILED_PRECONDITION` if `consumed`/`expired`), returns `reserved_qty` → `available_qty`, writes `release` movements, enqueues `MaterialsReleased`.
- `GetReservation(GetReservationRequest)` — fetches reservation and its items by `reservation_id` or `reservation_key`.

## 5. Background Workers (`ServiceGroup`)

- **Outbox Relay:** Polls `outbox_events` (`FOR UPDATE SKIP LOCKED`, `250ms` fallback + immediate commit wakeup) and publishes to NATS JetStream stream `FORGE_MATERIALS` (`forge.materials.v1.>`).
- **Reservation TTL Sweeper:** Polls every `5s` (configurable) for `reservations WHERE status = 'reserved' AND expires_at IS NOT NULL AND expires_at <= NOW() FOR UPDATE SKIP LOCKED`, returning `reserved_qty` → `available_qty`, setting `status = 'expired'`, writing `expire` movements, and enqueuing `MaterialsReleased` (`reason = "reservation_expired"`).

## 6. Dev Starter Catalog (`SEED_DEFAULT_MATERIALS=true`)

When `SEED_DEFAULT_MATERIALS=true` and `materials` table is empty on startup, seeds 6 Middle-earth materials:
1. `mithril_ingot` — Mithril Ingot (`metal`, `ingot`, `legendary`, qty `12`, threshold `5`)
2. `star_iron_bar` — Star-Iron Bar (`metal`, `bar`, `rare`, qty `30`, threshold `10`)
3. `elven_silver` — Elven Silver (`metal`, `ingot`, `rare`, qty `45`, threshold `15`)
4. `mallorn_timber` — Mallorn Timber (`wood`, `plank`, `rare`, qty `24`, threshold `8`)
5. `noldorin_moonstone` — Noldorin Moonstone (`gem`, `shard`, `legendary`, qty `6`, threshold `8` — starts low-stock to showcase UI alert!)
6. `ithildin_dust` — Ithildin Dust (`reagent`, `gram`, `rare`, qty `80`, threshold `20`)

## 7. Acceptance Criteria

- [x] `proto/forge/materials/v1/{service,events}.proto` pass `buf lint` with zero warnings.
- [x] `rivendell-forge-materials` compiles under Swift 6 strict concurrency and passes unit tests (`swift test`) + live Postgres/NATS integration tests (`RUN_INTEGRATION_TESTS=1 swift test`) covering schema isolation, gRPC atomic reserve/consume/release/TTL-expire, REST CRUD/adjustments, and `FORGE_MATERIALS` JetStream outbox delivery.
- [x] Multi-stage `Containerfile` builds and runs cleanly in `infra/compose.yml` alongside `postgres`, `nats`, `identity`, `smiths`, `web`, and `gateway`.
- [x] `rivendell-forge-web` adds the **Materials Vault** page (`/materials`) and live **Materials (Swift)** health dot, passing `make gen-api`, `make typecheck`, `make lint`, and `make test`.
- [x] End-to-end smoke verification through `http://localhost:8080` and native gRPC `:9093`.
