# Materials Service Design Decisions (`rivendell-forge-materials`)

> **Status:** Implemented (2026-12-13) — formalized in **ADR 0010** + **`specs/004-materials-service.md`** + Protobuf/OpenAPI contracts.

## 1. Locked Domain & Functional Decisions

| Area | Decision |
| --- | --- |
| **Service & Repo** | New sibling polyrepo `rivendell-forge-materials` (Swift 6), dedicated Postgres schema `materials` & role `materials_user`. |
| **Stock Accounting Model** | Materialized counters (`available_qty`, `reserved_qty`) on `materials` + `reservations` table (`reserved` / `consumed` / `released` / `expired`) + append-only `stock_movements` audit ledger (`restock`, `adjustment`, `reserve`, `release`, `consume`, `expire`). |
| **Atomic gRPC Reservations** | Internal gRPC `forge.materials.v1.MaterialsService` (`:9093`): `CheckAvailability`, `ReserveMaterials` (all-or-nothing, deadlock-safe `ORDER BY material_id FOR UPDATE`, idempotent by `reservation_key`), `ConsumeReservation`, `ReleaseReservation`, `GetReservation`. |
| **Reservation Expiration** | Optional `expires_at` TTL on reservations + lightweight background sweeper releasing expired reservations back to `available_qty` (runs inside `ServiceGroup`). |
| **RBAC Split** | `GET /v1/materials` & `GET /v1/materials/{id}`: any authenticated role; movement history & reservations: forge staff (`steward`, `master_smith`, `smith`); create/update/restock/adjust: `steward` & `master_smith` only; internal gRPC reservations: valid Ed25519 JWT with `steward`, `master_smith`, or `smith`. |
| **Starter Seed Data** | Opt-in `SEED_DEFAULT_MATERIALS=true` (enabled in Compose, disabled in integration tests) seeds 6 iconic Middle-earth materials (Mithril Ingot, Star-Iron Bar, Mallorn Timber, Elven Silver, Noldorin Moonstone, Ithildin Dust) when the table is empty. |

## 2. Locked Swift 6 Technical Stack (ADR 0010)

| Layer | Technology |
| --- | --- |
| **HTTP REST** | **Hummingbird 2** (`:8083`) — Swift 6 structured concurrency native |
| **Internal gRPC** | **`grpc-swift-2`** (`GRPCCore` + `GRPCNIOTransportHTTP2` + `GRPCProtobuf`, `:9093`) with health checking & reflection |
| **Lifecycle** | **`swift-service-lifecycle`** (`ServiceGroup` orchestrating HTTP, gRPC, Postgres pool, Outbox Relay, and Reservation TTL Sweeper with graceful `SIGTERM`/`SIGINT` shutdown) |
| **Database** | **`postgres-nio`** (`PostgresClient`) with raw parameterized SQL + embedded SQL migrations + Hexagonal `UnitOfWork` (`materials`, `reservations`, `stock_movements`, `outbox_events`) |
| **Async Events** | Zero-C-dependency pure **SwiftNIO NATS 2.x** JetStream client (`$JS.API.STREAM.CREATE` + `HPUB` with `Nats-Msg-Id` headers + `PubAck` JSON verification on `FORGE_MATERIALS`; avoids `libsodium-devel` from `nats.swift`) via Transactional Outbox (`FOR UPDATE SKIP LOCKED`) |
| **AuthN / AuthZ** | Stateless Ed25519 JWKS verification using **`swift-crypto`** (`Curve25519.Signing.PublicKey`) + cached JWKS from `identity` (shared across HTTP middleware and gRPC interceptor) |
| **Logging** | Structured JSON logs (`swift-log`) + optional `LOG_DIR` UTC daily-rolling JSONL writer (`materials-YYYY-MM-DD.log`, tee'd with `stdout`) |
| **Host Toolchain & OCI** | Native `dnf install swift-lang` on Fedora 45 for local builds/tests; multi-stage `Containerfile` (`swift:6.3-noble` → `swift:6.3-noble-slim`, non-root) for reproducible Compose builds |

## 3. Full Vertical Slice Scope

1. **Docs & Contracts (`rivendell-forge-docs`):**
   - `docs/adr/0010-swift-service-stack-and-testing.md`
   - `specs/004-materials-service.md`
   - `proto/forge/materials/v1/service.proto` (internal gRPC) & `proto/forge/materials/v1/events.proto` (`FORGE_MATERIALS` events, `buf lint` clean)
   - `openapi/materials-v1.yaml` (REST catalog, adjustments, movement audit, reservations view)
   - `bruno/materials-v1/` (both REST and native Bruno gRPC requests)
   - `infra/postgres/init/01-init-schemas.sh` (`materials` schema + `materials_user`), `infra/caddy/Caddyfile` (`/v1/materials*`, `/health/materials`), and `infra/compose.yml`
2. **Backend (`rivendell-forge-materials`):**
   - Hexagonal Swift 6 service with unit tests (in-memory fakes) + live Compose integration tests (Postgres schema isolation, gRPC atomic reserve/consume/release/expire, REST CRUD/adjustments, Outbox → `FORGE_MATERIALS` JetStream).
3. **Frontend (`rivendell-forge-web`):**
   - Regenerate OpenAPI types (`materials.d.ts`) via `make gen-api`.
   - Add **Materials Vault** page (`/materials`) in Dark Elven Twilight Forge aesthetic: catalog cards with rarity & low-stock indicators, restock/adjust modal (`steward`/`master_smith`), movement history & active reservations drawer (staff), and live **Materials (Swift)** dot in the sidebar service health pill.
