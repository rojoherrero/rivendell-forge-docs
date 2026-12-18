# Spec 002: Smiths / Workforce Service (`rivendell-forge-smiths`)

- **Status:** Implemented *(Slice 2 + Slice 2.5 Transactional Outbox & `FORGE_DLQ`)*
- **Slice:** Slice 2 *(hardened in Slice 2.5)*
- **Language:** Rust
- **Repository:** `rivendell-forge-smiths`
- **Default Local Port:** `8082`
- **Related ADRs:** [ADR 0001](../docs/adr/0001-tech-stack-and-messaging.md), [ADR 0002](../docs/adr/0002-polyrepo-and-contracts.md), [ADR 0003](../docs/adr/0003-auth-and-workforce-boundary.md), [ADR 0004](../docs/adr/0004-local-infra-and-messaging-reliability.md), [ADR 0005](../docs/adr/0005-service-internal-architecture.md), [ADR 0007](../docs/adr/0007-rust-service-stack-and-testing.md)
- **Contracts:** [OpenAPI](../openapi/smiths-v1.yaml) | [Protobuf Events](../proto/forge/smiths/v1/events.proto) | [Consumed Identity Events](../proto/forge/identity/v1/events.proto)

---

## 1. Goal

Manage the Forge of Rivendell's artisan workforce (`smiths`) in Rust while proving real cross-language async and auth integration with Slice 1 (`identity` in Go):

1. **Stateless Ed25519 JWT/JWKS authentication & RBAC** — verify Access JWTs issued by `identity` locally via cached JWKS public keys (zero per-request calls to `identity`).
2. **Idempotent event-driven onboarding & deactivation** — consume Protobuf lifecycle events from `FORGE_IDENTITY` over NATS JetStream, automatically provisioning/updating/deactivating smith profiles with Postgres-backed `processed_events` deduplication inside the same `UnitOfWork` (`TxScope`) transaction.
3. **Workforce enrichment & discovery REST API** — allow stewards and master smiths to enrich ranks, specialties, and bios; allow smiths to update their own availability; allow authenticated users to browse/filter the forge roster; emit `FORGE_SMITHS` domain events for downstream services (Slices 3+).

## 2. Non-Goals

- Commission assignment, workload capacity scheduling, or shift calendars (owned by `commissions` / `workshop` in future slices).
- Creating user accounts or managing passwords/roles directly in `smiths` (remains exclusively in `identity`).
- Synchronous HTTP calls to `identity` for profile lookups (only `/.well-known/jwks.json` is fetched and cached).

## 3. Domain Model (`smiths` PostgreSQL Schema)

All tables live exclusively inside the `smiths` schema owned by `smiths_user` (strictly isolated from `identity` and `public`):

1. **`smiths`**
   - `identity_id` (`UUID`, primary key — links 1:1 to `identity` without cross-schema DB foreign keys)
   - `email` (`TEXT`, not null, default `''`)
   - `display_name` (`TEXT`, not null)
   - `rank` (`TEXT`, not null — `apprentice` | `journeyman` | `master`)
   - `availability` (`TEXT`, not null — `available` | `forging` | `resting` | `unavailable`)
   - `active` (`BOOLEAN`, not null, default `true`)
   - `bio` (`TEXT`, not null, default `''`, max 500 chars)
   - `created_at` (`TIMESTAMPTZ`, not null)
   - `updated_at` (`TIMESTAMPTZ`, not null)
   - `deactivated_at` (`TIMESTAMPTZ`, nullable)
2. **`smith_specialties`**
   - `identity_id` (`UUID`, FK → `smiths.identity_id` ON DELETE CASCADE)
   - `specialty` (`TEXT`, not null — `blades` | `armor` | `mithril_work` | `runesmithing` | `jewelry` | `archery_fletching` | `restoration`)
   - Composite PK `(identity_id, specialty)`
3. **`processed_events`** (Idempotent Consumer Deduplication — ADR 0004)
   - `event_id` (`UUID`, primary key — `EventMetadata.event_id`)
   - `event_type` (`TEXT`, not null)
   - `processed_at` (`TIMESTAMPTZ`, not null)
4. **`outbox_events`** *(Transactional Outbox — Slice 2.5)*
   - Same schema as `identity.outbox_events` (`id`, `event_id`, `subject`, `correlation_id`, `payload`, `created_at`, `published_at`, `attempts`, `last_error`, `next_attempt_at` + partial pending index). Outbound `FORGE_SMITHS` events are enqueued via `SmithTx::enqueue_event` inside the same DB transaction and published by a background `OutboxRelay` (`FOR UPDATE SKIP LOCKED`, `tokio::sync::Notify` commit wakeup, bounded exponential backoff `1s`–`30s`).

## 4. Stateless JWT / JWKS Verification

- Fetch Ed25519 (`OKP` / `Ed25519` / `EdDSA`) public keys from `IDENTITY_JWKS_URL` (default `http://localhost:8081/.well-known/jwks.json`; in Compose `http://identity:8081/.well-known/jwks.json`) using `reqwest` (`rustls-tls`).
- Cache keys in memory keyed by `kid` with a configurable TTL (default **5 minutes**).
- If an incoming JWT references an unknown `kid`, trigger a single rate-limited on-demand JWKS refresh (e.g., max once per 10 seconds) to handle key rotation seamlessly.
- If Ed25519 signature verification fails (`InvalidSignature`, e.g., after `identity` restarts with a new ephemeral signing key under the same `kid`), attempt a single rate-limited on-demand JWKS refresh (respecting `JWKS_MIN_REFRESH_SECS`) and re-verify once; if refresh fails or is throttled, return `401 Unauthorized` (matching `materials`, avoiding `503` amplification). *(Added in Slice 4.4.)*
- Validate on every protected request:
  - Header `alg == "EdDSA"` and matching `kid`
  - Valid Ed25519 signature
  - `iss == JWT_ISSUER` (default `"rivendell-forge-identity"`)
  - `aud == JWT_AUDIENCE` (default `"rivendell-forge"`)
  - `exp` not expired (leeway: 30s)
  - `sub` parses as a valid UUID (`identity_id`) and `roles` list is extracted.

## 5. Inbound NATS JetStream Consumer (`FORGE_IDENTITY`)

- **Stream:** `FORGE_IDENTITY` (filter subject: `forge.identity.v1.>`)
- **Durable Pull Consumer:** `smiths-identity-sync` (`AckPolicy::Explicit`, `DeliverPolicy::All`)
- **Startup resilience:** If `FORGE_IDENTITY` does not exist yet when `smiths` starts (e.g., `smiths` boots slightly before `identity`), retry binding with exponential backoff rather than crashing.
- **Transactional Idempotency:** Every event is handled inside a single `UnitOfWork` (`TxScope`):
  1. Insert `(event_id, event_type, now)` into `processed_events` with `ON CONFLICT (event_id) DO NOTHING`.
  2. If 0 rows were inserted, the event was already processed — commit/drop tx and `ack` immediately without side effects or duplicate outbound events.
  3. Otherwise apply the domain mutation, enqueue any resulting `FORGE_SMITHS` event into `outbox_events` (propagating `correlation_id` and setting `causation_id = incoming.metadata.event_id`), commit `TxScope`, and `ack`.
  4. **Retry & Dead-Letter Queue (`FORGE_DLQ`, subjects `forge.dlq.>`):**
     - `max_deliver` (`NATS_MAX_DELIVER`, default `5`) and `nak_delay` (`NATS_NAK_DELAY_MS`, default `2000` ms).
     - **Decode error (poison pill):** Publish raw payload to `forge.dlq.smiths.<original_subject>` with diagnostic headers (`Nats-Msg-Id`, `X-DLQ-Original-Subject`, `X-DLQ-Consumer`, `X-DLQ-Reason: decode_error`, `X-DLQ-Error`, `X-DLQ-Delivery-Count`, `X-Correlation-Id`), then `AckKind::Term` (or `Nak` if DLQ publish fails so no message is lost).
     - **Handler error (transient):** If `delivered >= max_deliver`, publish to `FORGE_DLQ` (`X-DLQ-Reason: max_deliver_exceeded`) and `Term`; otherwise `AckKind::Nak(Some(nak_delay))`.

### Event Reaction Rules

| Inbound Subject & Message | Worker Role Check | Domain Action | Outbound Event |
| --- | --- | --- | --- |
| `forge.identity.v1.created` (`IdentityCreated`) | Contains `ROLE_SMITH` or `ROLE_MASTER_SMITH` | Upsert baseline smith (`rank = master` if `ROLE_MASTER_SMITH`, else `journeyman`; `availability = available`; `active = true`; `specialties = []`) | `forge.smiths.v1.onboarded` |
| `forge.identity.v1.created` (`IdentityCreated`) | Neither worker role (e.g. `steward` or `patron` only) | Record `event_id` in `processed_events`; no smith created | None |
| `forge.identity.v1.roles_updated` (`IdentityRolesUpdated`) | Existing smith gains `ROLE_MASTER_SMITH` | Ensure `active = true`, `deactivated_at = NULL`, promote `rank = master` | `forge.smiths.v1.profile_updated` (if changed) |
| `forge.identity.v1.roles_updated` (`IdentityRolesUpdated`) | Existing smith holds `ROLE_SMITH` (without `ROLE_MASTER_SMITH`) | Ensure `active = true`, `deactivated_at = NULL`; if previously `master`, set `rank = journeyman` | `forge.smiths.v1.profile_updated` (if changed) |
| `forge.identity.v1.roles_updated` (`IdentityRolesUpdated`) | Existing smith loses all worker roles | Set `active = false`, `availability = unavailable`, `deactivated_at = now` | `forge.smiths.v1.deactivated` (`reason: "worker_roles_removed"`) |
| `forge.identity.v1.roles_updated` (`IdentityRolesUpdated`) | No existing smith, now has worker role | Provision stub smith (`display_name = "Smith <short_id>"`, `email = ""`, derived `rank`, `availability = available`, `active = true`) | `forge.smiths.v1.onboarded` |
| `forge.identity.v1.deactivated` (`IdentityDeactivated`) | Existing active smith | Set `active = false`, `availability = unavailable`, `deactivated_at = now` | `forge.smiths.v1.deactivated` (preserving `reason`) |
| `forge.identity.v1.deactivated` (`IdentityDeactivated`) | Non-existent or already inactive smith | Record `event_id` in `processed_events`; no-op | None |

## 6. Outbound NATS JetStream Events (`FORGE_SMITHS`)

- **Stream name:** `FORGE_SMITHS` (subjects: `forge.smiths.v1.>`, ensured by `smiths` on startup)
- **Serialization:** Protobuf binary payload defined in [proto/forge/smiths/v1/events.proto](../proto/forge/smiths/v1/events.proto).
- **NATS Message Headers:**
  - `Nats-Msg-Id`: `<event_id>`
  - `X-Event-Type`: canonical subject (e.g. `forge.smiths.v1.onboarded`)
  - `X-Correlation-Id`: propagated HTTP `X-Request-Id` or inbound event `correlation_id`

| Subject | Protobuf Message | Trigger |
| --- | --- | --- |
| `forge.smiths.v1.onboarded` | `forge.smiths.v1.SmithOnboarded` | New smith profile provisioned from an identity event |
| `forge.smiths.v1.profile_updated` | `forge.smiths.v1.SmithProfileUpdated` | Rank, specialties, display name, or bio changed (REST or role sync) |
| `forge.smiths.v1.availability_changed` | `forge.smiths.v1.SmithAvailabilityChanged` | Availability changed via REST |
| `forge.smiths.v1.deactivated` | `forge.smiths.v1.SmithDeactivated` | Active smith transitioned to inactive via identity deactivation or worker-role removal |

## 7. HTTP API Summary

Full request/response schemas are defined in [openapi/smiths-v1.yaml](../openapi/smiths-v1.yaml).

| Method & Path | AuthZ | Behavior |
| --- | --- | --- |
| `GET /healthz` | Public | Returns `200 OK` `{ "status": "ok" }` if process is alive |
| `GET /readyz` | Public | Checks Postgres ping (`smiths` schema) + NATS connection; returns `200` or `503` |
| `GET /v1/smiths` | Authenticated (any role) | Lists smiths with optional filters (`active`, `rank`, `availability`, `specialty`) and pagination (`limit`, `offset`) |
| `GET /v1/smiths/me` | `smith` or `master_smith` | Fetches the authenticated caller's own smith profile (`404` if none exists) |
| `GET /v1/smiths/{identity_id}` | Authenticated (any role) | Fetches a single smith profile by `identity_id` |
| `PATCH /v1/smiths/{identity_id}` | `steward` or `master_smith` | Partially updates `display_name`, `rank`, `specialties`, and/or `bio`; rejects inactive smiths (`409`); emits `SmithProfileUpdated` if changed |
| `PUT /v1/smiths/{identity_id}/availability` | `steward`, `master_smith`, or self (`identity_id == sub`) | Updates smith `availability`; rejects inactive smiths (`409`); emits `SmithAvailabilityChanged` if changed |

## 8. Key Edge Cases & Failure Modes

- **Duplicate NATS delivery:** `processed_events` deduplicates strictly inside the same SQL transaction — re-delivering `IdentityCreated` or `IdentityDeactivated` produces zero DB changes and zero duplicate outbound events.
- **Updating an inactive smith:** Both `PATCH /v1/smiths/{identity_id}` and `PUT /v1/smiths/{identity_id}/availability` return `409 Conflict` (`code: "smith_inactive"`).
- **No-op updates:** Sending `PATCH` or `PUT /availability` with identical values returns `200 OK` without emitting a redundant NATS event.
- **RBAC boundary on self-service:** A `smith` can update their own availability, receives `403 Forbidden` if updating another smith's availability or calling `PATCH /v1/smiths/{id}`, and a `patron` receives `403 Forbidden` on all write endpoints and `/v1/smiths/me`.
- **JWKS unavailable at startup:** Service still boots and starts background JWKS sync; protected endpoints return `503 Service Unavailable` (or `401` if token invalid) until keys are fetched, and `/readyz` checks DB + NATS.
- **Role-only promotion (`IdentityRolesUpdated` without prior `IdentityCreated`):** Handled gracefully by provisioning a stub profile (`display_name = "Smith <first-8-chars>"`, `email = ""`) that can be enriched via `PATCH`, keeping `smiths` 100% decoupled from synchronous `identity` calls.

## 9. Acceptance Criteria

- [x] Embedded `sqlx::migrate!()` migrations run cleanly against the `smiths` Postgres schema using `smiths_user` (cannot touch `identity` or `public`).
- [x] `buf generate` produces Rust Protobuf bindings in `src/gen/proto/` for `forge.common.v1`, `forge.identity.v1`, and `forge.smiths.v1`.
- [x] Creating a `smith` in `rivendell-forge-identity` (Go) automatically provisions a `smith` profile in `rivendell-forge-smiths` (Rust) via NATS JetStream and emits `forge.smiths.v1.onboarded` via `outbox_events`.
- [x] Re-delivering an already processed `event_id` is safely ignored via `processed_events`; corrupt poison pills and exhausted retries (`max_deliver`) route cleanly to `FORGE_DLQ`.
- [x] Stateless Ed25519 JWT/JWKS authentication verifies tokens issued by `identity` and enforces RBAC (`steward`, `master_smith`, `smith`, `patron`).
- [x] Enriching rank/specialties/bio (`PATCH`) and updating availability (`PUT`) persist changes and relay valid Protobuf events via Transactional Outbox to `FORGE_SMITHS`.
- [x] Promoting or deactivating an identity in `identity` synchronizes rank/active status in `smiths` and emits `SmithProfileUpdated` / `SmithDeactivated`.
- [x] `cargo fmt --check`, `cargo clippy --all-targets -- -D warnings`, `cargo test` (unit fakes), and `cargo test -- --ignored` (integration against Postgres + NATS) all pass.
- [x] Multi-stage `Containerfile` (`rust:alpine` `musl` → `gcr.io/distroless/static-debian12:nonroot`) builds a slim non-root image (< 25 MB) with `--healthcheck` support and runs cleanly in `infra/compose.yml`.
