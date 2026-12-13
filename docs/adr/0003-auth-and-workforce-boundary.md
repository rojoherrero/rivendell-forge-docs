# ADR 0003: Dedicated Identity Service and Event-Driven Smiths Workforce

- **Status:** Accepted
- **Date:** 2026-12-13

## Context

Managing forge workers (`smiths`) is closely tied to authentication and authorization—who can administer the forge, who is a Master Smith vs. Apprentice, and what happens when a worker's account is deactivated. We also want to avoid JVM-based IdPs (such as Keycloak) and practice building real microservice boundaries incrementally.

## Decision

1. **Separate Identity from Workforce Domain:**
   - **Slice 1 — `identity` (Go):** Dedicated Authentication & Authorization service responsible for user accounts, Argon2id password hashing, RBAC roles (`steward`, `master_smith`, `smith`, `patron`), short-lived **Ed25519** signed Access JWTs, a public `/.well-known/jwks.json` endpoint, and **DB-backed hashed/revocable Refresh Tokens**.
   - **Slice 2 — `smiths` (Rust):** Dedicated Workforce domain service responsible for forge worker profiles linked by `identity_id` (craft specialties, forge rank, availability/shifts, workload/assignments).
2. **Stateless JWT Verification:**
   - Downstream services (starting with `smiths`) verify Access JWTs locally using `identity`'s JWKS public keys (cached in memory with refresh) and enforce RBAC role claims without synchronous per-request calls to `identity`.
3. **Event-Driven Worker Provisioning & Deactivation:**
   - When a `steward` creates an identity with a worker role (`smith` or `master_smith`), updates roles, or deactivates an account, `identity` publishes Protobuf domain events (`IdentityCreated`, `IdentityRolesUpdated`, `IdentityDeactivated`) to NATS JetStream.
   - `smiths` consumes those events to automatically provision a baseline worker profile (ready to be enriched with specialties/rank via the Smiths REST API) or mark the worker inactive when deactivated.

## Consequences

- Security concerns (credentials, signing keys, token rotation/revocation) stay strictly isolated inside `identity`.
- Slices 1 and 2 immediately exercise real Go → NATS JetStream (Protobuf) → Rust async integration and real JWT/JWKS authentication across languages.
- Access tokens remain valid until their short expiry (e.g., 15 minutes) even after revocation; refresh tokens are immediately revocable in Postgres, and critical deactivation propagates asynchronously via `IdentityDeactivated`.
