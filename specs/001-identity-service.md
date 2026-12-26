# Spec 001: Identity Service (`rivendell-forge-identity`)

> [!NOTE]
> **Current Status (Updated Slice 10):** The Go implementation of `rivendell-forge-identity` is **on hold (bug & security fixes only)** pending an in-place **Rust rewrite in Slice 13** (ahead of Slice 16 public `POST /v1/auth/register`). Since Slice 1, configuration & secrets moved to YAML + OpenBao ([ADR 0011](../docs/adr/0011-config-and-secrets-vault.md)), OTel OTLP/HTTP observability was added in Slice 6 ([Spec 006](006-opentelemetry-observability.md)), and edge routing moved from Caddy to `rivendell-forge-gateway` (`:8080`) in Slice 9 ([Spec 009](009-edge-gateway-bff.md)). The historical Slice 1–3 spec is preserved below.

- **Status:** Implemented *(Slice 1 + Slice 2.5 Transactional Outbox + Slice 3 `GET /v1/identities`)*
- **Slice:** Slice 1 *(hardened in Slices 2.5 & 3)*
- **Language:** Go
- **Repository:** `rivendell-forge-identity`
- **Default Local Port:** `8081` (behind `:8080` Caddy Gateway)
- **Related ADRs:** [ADR 0001](../docs/adr/0001-tech-stack-and-messaging.md), [ADR 0002](../docs/adr/0002-polyrepo-and-contracts.md), [ADR 0003](../docs/adr/0003-auth-and-workforce-boundary.md), [ADR 0004](../docs/adr/0004-local-infra-and-messaging-reliability.md)
- **Contracts:** [OpenAPI](../openapi/identity-v1.yaml) | [Protobuf Events](../proto/forge/identity/v1/events.proto)

---

## 1. Goal

Provide centralized authentication, RBAC role management, Ed25519 JWT/JWKS issuance, revocable refresh tokens, and identity lifecycle events over NATS JetStream so downstream services (starting with `smiths` in Slice 2) can authenticate requests statelessly and react to worker onboarding/deactivation.

## 2. Non-Goals

- Self-service public registration or email verification (a `steward` provisions identities).
- Password reset emails, MFA/WebAuthn, or OAuth2/OIDC social login.
- Fine-grained per-resource ABAC permissions (coarse RBAC roles only).

## 3. Domain Model (`identity` PostgreSQL Schema)

All tables live exclusively inside the `identity` schema owned by `identity_user`:

1. **`identities`**
   - `id` (`UUID`, primary key, UUIDv7 preferred or UUIDv4)
   - `email` (`TEXT`, unique, stored normalized lowercase)
   - `display_name` (`TEXT`, not null)
   - `password_hash` (`TEXT`, not null — Argon2id PHC string)
   - `status` (`TEXT`, not null — `active` | `deactivated`)
   - `created_at`, `updated_at`, `deactivated_at` (`TIMESTAMPTZ`)
2. **`identity_roles`**
   - `identity_id` (`UUID`, FK → `identities.id` ON DELETE CASCADE)
   - `role` (`TEXT` — `steward` | `master_smith` | `smith` | `patron`)
   - Composite PK `(identity_id, role)`
3. **`refresh_tokens`**
   - `id` (`UUID`, primary key)
   - `identity_id` (`UUID`, FK → `identities.id` ON DELETE CASCADE)
   - `family_id` (`UUID`, not null — groups rotated tokens for reuse detection)
   - `token_hash` (`TEXT`, unique, not null — SHA-256 hex digest of opaque token)
   - `expires_at` (`TIMESTAMPTZ`, not null)
   - `revoked_at` (`TIMESTAMPTZ`, nullable)
   - `replaced_by_id` (`UUID`, nullable)
   - `created_at` (`TIMESTAMPTZ`, not null)
4. **`outbox_events`** *(Transactional Outbox — Slice 2.5)*
   - `id` (`BIGSERIAL`, primary key)
   - `event_id` (`UUID`, unique, not null)
   - `subject` (`TEXT`, not null)
   - `correlation_id` (`TEXT`, not null, default `''`)
   - `payload` (`BYTEA`, not null — serialized Protobuf event)
   - `created_at` (`TIMESTAMPTZ`, not null)
   - `published_at` (`TIMESTAMPTZ`, nullable)
   - `attempts` (`INTEGER`, not null, default `0`)
   - `last_error` (`TEXT`, nullable)
   - `next_attempt_at` (`TIMESTAMPTZ`, not null)
   - Partial index `idx_outbox_events_pending (next_attempt_at, id) WHERE published_at IS NULL`.

## 4. Cryptography & Token Lifecycle

- **Password hashing:** Argon2id (`time=3`, `memory=64 MiB`, `threads=4`, 16-byte random salt, 32-byte key). Never log plaintext passwords or hashes.
- **Signing keys:** Ed25519 (`EdDSA`). Loaded from PEM/base64 env config (`JWT_SIGNING_PRIVATE_KEY` + `JWT_KEY_ID`) for deterministic local runs, with support for multiple verification keys in JWKS for future key rotation.
- **Access JWT:**
  - TTL: **15 minutes** (configurable via env).
  - Header: `alg: "EdDSA"`, `typ: "JWT"`, `kid: "<key-id>"`.
  - Claims: `iss` (`"rivendell-forge-identity"`), `aud` (`"rivendell-forge"`), `sub` (`identity_id`), `email`, `roles` (`[]string`), `iat`, `exp`, `jti`.
- **Refresh Token:**
  - Opaque 32-byte cryptographically random URL-safe base64 string; only its SHA-256 hash is stored in Postgres.
  - TTL: **7 days** (configurable via env).
  - **Rotation & reuse detection:** Calling `/v1/auth/refresh` revokes the presented token and issues a new token in the same `family_id`. If an already-revoked token is presented again, revoke the entire `family_id` immediately and return `401 Unauthorized`.

## 5. Initial Steward Bootstrap

To avoid a chicken-and-egg problem on an empty database:
- On startup, if `identities` is empty and `BOOTSTRAP_STEWARD_EMAIL` + `BOOTSTRAP_STEWARD_PASSWORD` are configured, seed an active `steward` account idempotently (and emit `forge.identity.v1.created`).
- If `identities` already has rows, bootstrap is a no-op.

## 6. HTTP API Summary

Full request/response schemas are defined in [openapi/identity-v1.yaml](../openapi/identity-v1.yaml).

| Method & Path | AuthZ | Behavior |
| --- | --- | --- |
| `GET /healthz` | Public | Returns `200 OK` if process is alive |
| `GET /readyz` | Public | Checks Postgres ping + NATS connection; `200` or `503` |
| `GET /.well-known/jwks.json` | Public | Returns active Ed25519 public key(s) in standard JWKS (`OKP`/`Ed25519`) format |
| `POST /v1/auth/login` | Public | Verifies credentials for an `active` identity; returns Access JWT + Refresh Token |
| `POST /v1/auth/refresh` | Public (Refresh Token) | Rotates refresh token; returns new Access JWT + Refresh Token |
| `POST /v1/auth/logout` | Public (Refresh Token) | Revokes the presented refresh token (idempotent `204`) |
| `GET /v1/auth/me` | Authenticated | Returns caller's identity profile and current roles from DB |
| `GET /v1/identities` | `steward` | Lists identities with optional `status`, `role`, `limit` (`1..100`, default `50`), and `offset` (`>= 0`) filters, ordered by `created_at ASC, id ASC` |
| `POST /v1/identities` | `steward` | Creates an identity with 1+ roles; atomically enqueues `IdentityCreated` into `outbox_events` |
| `GET /v1/identities/{identity_id}` | `steward` or self | Fetches identity details |
| `PUT /v1/identities/{identity_id}/roles` | `steward` | Replaces roles (1+ required; prevents removing `steward` from the last active steward); atomically enqueues `IdentityRolesUpdated` |
| `POST /v1/identities/{identity_id}/deactivate` | `steward` | Marks identity `deactivated` (prevents deactivating the last active steward), revokes all active refresh tokens, atomically enqueues `IdentityDeactivated` |

## 7. NATS JetStream Events

- **Stream name:** `FORGE_IDENTITY` (subjects: `forge.identity.v1.>`)
- **Serialization:** Protobuf binary payload defined in [proto/forge/identity/v1/events.proto](../proto/forge/identity/v1/events.proto).
- **NATS Message Headers:**
  - `Nats-Msg-Id`: `<event_id>` (enables JetStream server-side deduplication)
  - `X-Event-Type`: e.g. `forge.identity.v1.created`
  - `X-Correlation-Id`: HTTP `X-Request-Id` / correlation ID

| Subject | Protobuf Message | Trigger |
| --- | --- | --- |
| `forge.identity.v1.created` | `forge.identity.v1.IdentityCreated` | Identity created (including initial steward bootstrap) |
| `forge.identity.v1.roles_updated` | `forge.identity.v1.IdentityRolesUpdated` | Identity roles changed (only emitted if the role set actually changed) |
| `forge.identity.v1.deactivated` | `forge.identity.v1.IdentityDeactivated` | Identity transitioned from `active` to `deactivated` |

## 8. Key Edge Cases & Failure Modes

- **Duplicate email:** `POST /v1/identities` returns `409 Conflict` (case-insensitive match).
- **Deactivated account login/refresh:** Returns `401 Unauthorized` without leaking whether the email exists on login.
- **Last active steward guard:** Rejects self-deactivation or removing `steward` role when it would leave zero active stewards (`409 Conflict`).
- **Already deactivated identity:** `POST /v1/identities/{id}/deactivate` is idempotent (`200 OK` without emitting a duplicate deactivation event).
- **NATS temporarily unavailable on write (Transactional Outbox):** Outbound events are persisted atomically in `outbox_events` inside the same Postgres transaction as the domain write (`UnitOfWork.WithinTx`). A background `OutboxRelay` (`FOR UPDATE SKIP LOCKED`, `250ms` fallback poll + immediate commit wakeup, bounded exponential backoff `1s`–`30s`) publishes to JetStream with `Nats-Msg-Id = event_id` for idempotent delivery.

## 9. Acceptance Criteria

- [x] Migrations run cleanly against the `identity` Postgres schema using `identity_user` (cannot touch `smiths` schema).
- [x] Initial `steward` bootstraps cleanly, logs in, and receives a valid Ed25519 Access JWT + Refresh Token.
- [x] `/.well-known/jwks.json` returns a valid JWKS that independently verifies the issued Access JWT.
- [x] Refresh token rotation works, and replaying an already-rotated token revokes the token family and returns `401`.
- [x] Creating a `smith`, updating roles, and deactivating the account each atomically enqueue and relay valid Protobuf events via `outbox_events` to `FORGE_IDENTITY` on NATS JetStream.
- [x] Multi-stage `Containerfile` builds a non-root `scratch` / `distroless/static:nonroot` image under 20 MB with `--healthcheck` support.
- [x] Unit tests (crypto/JWT/domain guards/HTTP/NATS/Postgres fakes) and integration tests (real Postgres + NATS) pass via `make test` / `make test-integration`.
