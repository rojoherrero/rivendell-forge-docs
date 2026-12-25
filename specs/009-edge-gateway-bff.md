# Slice 9 Spec — Unified Rust Edge Gateway & Lean BFF (`rivendell-forge-gateway`)

> **Status:** Implemented (2026-12-25) *(Decisions locked in [ADR 0014](../docs/adr/0014-edge-gateway-and-lean-bff.md))*  
> **Depends on:** [ADR 0002](../docs/adr/0002-polyrepo-and-contracts.md), [ADR 0003](../docs/adr/0003-auth-and-workforce-boundary.md), [ADR 0005](../docs/adr/0005-service-internal-architecture.md), [ADR 0007](../docs/adr/0007-rust-service-stack-and-testing.md), [ADR 0011](../docs/adr/0011-config-and-secrets-vault.md), [ADR 0012](../docs/adr/0012-opentelemetry-and-distributed-observability.md), [ADR 0013](../docs/adr/0013-microfrontends-architecture.md), [ADR 0014](../docs/adr/0014-edge-gateway-and-lean-bff.md).

---

## 1. Goals

1. Replace the `caddy:2-alpine` reverse proxy at `:8080` with a lean, rootless **Rust Edge Gateway + Token-Handler BFF** (`rivendell-forge-gateway`, `axum` + `reqwest` + `rustls`, static `musl` on `distroless/static-debian12:nonroot`).
2. Eliminate browser-side JWT and refresh-token storage (`sessionStorage`) by issuing **AES-256-GCM AEAD-encrypted `HttpOnly; SameSite=Lax` cookies** (`forge_session`) with automatic server-side **single-flight refresh** and stateless CSRF protection.
3. Enforce **Defense-in-Depth first-layer Ed25519 JWT authentication** via a cached `identity` JWKS verifier on all protected `/v1/*` routes for both browser cookie sessions and direct `Authorization: Bearer` clients (Bruno, future Slice 13 Android App).
4. Add targeted per-IP rate limiting on public auth endpoints, uniform `{code, message, request_id}` edge JSON errors, aggregated `GET /bff/health`, and full ADR 0011 (YAML + OpenBao `SESSION_KEY_FILE`) and ADR 0012 (opt-in OTel OTLP/HTTP traces & logs + JSONL `trace_id`/`span_id`) parity.
5. Simplify `rivendell-forge-web` to use `/bff/auth/*`, `/bff/health`, and `X-Forge-CSRF: 1` with **zero changes** to `mf-inventory`, `mf-workforce`, and `mf-commerce`.

## 2. Non-Goals

- Public patron self-registration backend (`POST /v1/auth/register` — Slice 11; the gateway pre-whitelists `/v1/auth/register` and `/bff/auth/register` in its public/rate-limited route policy so Slice 11 plugs in cleanly).
- Full domain payload composition / GraphQL federation (keep BFF lean: Token-Handler + `/bff/health` only).
- TLS termination / ACME certificates (local single-origin HTTP on `http://localhost:8080`; `cookie.secure` is configurable for HTTPS deployments).
- External session store (Redis/Valkey) — stateless AEAD cookie avoids extra containers/RAM.

---

## 3. Routing & Auth Policy Table (`:8080`)

| Path Pattern | Upstream / Handler | Edge JWT AuthN | Rate Limited | Notes |
| --- | --- | --- | --- | --- |
| `GET /healthz`, `GET /readyz` | Gateway local handler | Public | No | Excluded from OTel spans |
| `GET /bff/health` | Gateway concurrent aggregator | Public | No | Probes `identity`, `smiths`, `materials`, `commissions` `/readyz` |
| `POST /bff/auth/login` | Gateway BFF → `identity:8081` | Public (CSRF checked) | Yes | Sets `forge_session` `HttpOnly` cookie, returns `{user}` |
| `GET /bff/auth/session` | Gateway BFF → `identity:8081` | Cookie (auto-refresh) | No | Returns `{user}` or `401` (clears invalid cookie) |
| `POST /bff/auth/logout` | Gateway BFF → `identity:8081` | Public (CSRF checked) | No | Best-effort token revoke + clears `forge_session` (`204`) |
| `GET /.well-known/jwks.json` | Proxy → `identity:8081` | Public | No | Ed25519 JWKS passthrough |
| `POST /v1/auth/login`, `/v1/auth/register` | Proxy → `identity:8081` | Public | Yes | Preserved for Bruno & Slice 13 Android |
| `POST /v1/auth/refresh`, `/v1/auth/logout` | Proxy → `identity:8081` | Public | No | Preserved for Bruno & Slice 13 Android |
| `/v1/auth/me`, `/v1/identities*` | Proxy → `identity:8081` | **Required** (Bearer or Cookie) | No | Strips `Cookie`, forwards `Authorization: Bearer` |
| `/v1/smiths*` | Proxy → `smiths:8082` | **Required** (Bearer or Cookie) | No | Strips `Cookie`, forwards `Authorization: Bearer` |
| `/v1/materials*` | Proxy → `materials:8083` | **Required** (Bearer or Cookie) | No | Strips `Cookie`, forwards `Authorization: Bearer` |
| `/v1/commissions*` | Proxy → `commissions:8084` | **Required** (Bearer or Cookie) | No | Strips `Cookie`, forwards `Authorization: Bearer` |
| `/health/{identity,smiths,materials,commissions}` | Proxy → `<svc>/readyz` | Public | No | Preserved for CLI & health scripts |
| `/mf/inventory/*` | Strip `/mf/inventory` → `mf-inventory:8080` | Public | No | Preserves `Cache-Control` & `Content-Type` headers |
| `/mf/workforce/*` | Strip `/mf/workforce` → `mf-workforce:8080` | Public | No | Preserves `Cache-Control` & `Content-Type` headers |
| `/mf/commerce/*` | Strip `/mf/commerce` → `mf-commerce:8080` | Public | No | Preserves `no-cache` on `entry.js` & `immutable` + `application/wasm` |
| `/*` (fallback) | Proxy → `web:8080` | Public | No | Staff Console Host SPA |

---

## 4. BFF Session Cookie, Refresh & CSRF Semantics

### 4.1 AEAD Session Cookie (`forge_session`)
- **Plaintext JSON:** `{"a":"<access_token>","r":"<refresh_token>"}` (compact keys keep total cookie well under 1 KB).
- **Cipher:** AES-256-GCM with a random 96-bit (12-byte) nonce per seal and fixed AAD (`"rivendell-forge-session-v1"`).
- **Encoding:** `v1.<base64url(nonce || ciphertext || tag)>`.
- **Key management:** 32-byte key loaded from `SESSION_KEY_FILE` (base64 or 64-char hex), seeded & persisted by OpenBao (`secret/forge/gateway`, mounted at `/run/secrets/session_key`, `0400`, UID `65532`). Fail-fast on startup if missing or invalid length.
- **Attributes:** `HttpOnly; SameSite=Lax; Path=/; Max-Age=<session_ttl_seconds>` (`; Secure` appended when `session.cookie_secure == true`).

### 4.2 Server-Side Single-Flight Refresh
- On `GET /bff/auth/session` or any cookie-authenticated `/v1/*` call:
  1. Decrypt `forge_session` → `(access_token, refresh_token)`. If decryption fails, reject with `401` and clear `forge_session`.
  2. Verify `access_token` locally via cached Ed25519 JWKS.
  3. If valid and not within `session.refresh_skew` (default `30s`) of `exp`, proceed immediately with `Authorization: Bearer <access_token>`.
  4. If expired (or within `refresh_skew`), acquire an in-process **single-flight slot** keyed by `sha256(refresh_token)`:
     - Only the leader calls `POST identity:8081/v1/auth/refresh` with `{"refresh_token": "..."}`.
     - Concurrent followers await the same result and reuse the freshly rotated `(new_access_token, new_refresh_token)`.
     - Attach updated `Set-Cookie: forge_session=<new_aead>` to the response.
     - If refresh fails (`401` revoked/expired), clear `forge_session` (`Max-Age=0`) and return `401 Unauthorized`.

### 4.3 Stateless CSRF Defense
- Applies to cookie-authenticated state-changing methods (`POST`, `PUT`, `PATCH`, `DELETE`) on `/v1/*` and `/bff/auth/*` (including `/bff/auth/login` and `/bff/auth/logout`).
- Requests carrying an explicit `Authorization: Bearer` header (Bruno / Android / CLI) bypass CSRF checks.
- Checks:
  1. `X-Forge-CSRF` header equals `"1"`.
  2. If `Origin` header is present, it must match `csrf.allowed_origins` (default `["http://localhost:8080"]`).
  3. If `Sec-Fetch-Site` header is present, it must be `"same-origin"` or `"none"`.
- Failure returns `403 Forbidden` with `{"code":"csrf_rejected","message":"...","request_id":"..."}`.

### 4.4 Uniform Edge Error Contract
- Every edge-generated `401`, `403`, `429`, `502`, `503`, `504` response returns:
  ```json
  {"code":"unauthorized","message":"Missing or invalid authentication credentials","request_id":"<uuid>"}
  ```
- Every response includes `X-Request-Id` (preserved from incoming header or generated as UUID v4).

### 4.5 Aggregated Health Endpoint (`GET /bff/health`)
- Probes `identity`, `smiths`, `materials`, and `commissions` `/readyz` concurrently with `health.probe_timeout` (default `2s`):
  ```json
  {
    "status": "ok",
    "services": {
      "identity": true,
      "smiths": true,
      "materials": true,
      "commissions": true
    }
  }
  ```
  (`status` is `"degraded"` if any service is `false`; HTTP status remains `200` so the Staff Console UI always renders per-service dots cleanly.)

---

## 5. Host App Shell Simplification (`rivendell-forge-web`)

- Remove `sessionStorage` (`rf_refresh_token`), `accessTokenMemory`, and the browser single-flight `401` refresh loop from `src/api/client.ts`.
- `authorizedFetch` & `authMiddleware` send `credentials: "same-origin"` and attach `X-Forge-CSRF: 1` on mutating methods (`POST`, `PUT`, `PATCH`, `DELETE`).
- `AuthContext.tsx` calls `GET /bff/auth/session` on boot, `POST /bff/auth/login` on sign-in, and `POST /bff/auth/logout` on sign-out.
- `Layout.tsx` `ServiceHealthPill` replaces 4 separate `/health/*` queries with 1 `GET /bff/health` query.
- Zero changes required in `rivendell-forge-mf-inventory`, `rivendell-forge-mf-workforce`, or `rivendell-forge-mf-commerce`.

---

## 6. Acceptance Criteria

- [x] `rivendell-forge-gateway` passes `make fmt`, `make lint` (`clippy -D warnings`), `make test`, `make coverage` (**86.74%** pure prod line coverage, 19/19 tests, max source file **286 LOC**, zero infra/OTel imports in `domain/`/`app/`), and builds a minimal non-root static `musl` OCI image (**7.58 MB**, **3.2 MB** live RAM, `--healthcheck`).
- [x] `rivendell-forge-web` passes `make typecheck`, `make lint`, `make coverage` (**96.67%** lines, 19/19 tests), `make build`, and `make build-image` with zero `sessionStorage` token usage.
- [x] `rivendell-forge-docs/infra/` wires OpenBao (`secret/forge/gateway` → `secrets_gateway` `tmpfs` `0400`), `infra/config/gateway.yaml`, and `compose.yml` (removing `caddy:2-alpine` & `infra/caddy/`).
- [x] Live full-stack E2E (`infra/up.sh --observability --reset` + `infra/up.sh --no-build`) verifies:
  - Missing/expired/tampered JWT on `/v1/smiths`, `/v1/materials`, `/v1/commissions`, `/v1/auth/me` fails fast at `:8080` with `401` `{code, message, request_id}` without hitting downstream services.
  - Browser BFF login (`POST /bff/auth/login`) sets `HttpOnly; SameSite=Lax` `forge_session` cookie with zero raw tokens in JSON; `GET /bff/auth/session`, `/v1/smiths`, `/v1/materials`, `/v1/commissions`, and `/bff/health` work via cookie; CSRF check rejects cookie `POST` missing `X-Forge-CSRF: 1` with `403`; `POST /bff/auth/logout` revokes refresh token and clears cookie.
  - Direct Bearer JWT requests (Bruno / future Android) continue working end-to-end on `/v1/auth/login` → `/v1/*` with zero CSRF friction.
  - Rate limiting on `/v1/auth/login` and `/bff/auth/login` triggers `429 Too Many Requests` with `Retry-After` & uniform error JSON.
  - All 3 MFEs (`/mf/inventory/*`, `/mf/workforce/*`, `/mf/commerce/*`) preserve exact `no-cache` / `immutable` / `application/wasm` headers and failure isolation.
  - Grafana Tempo shows unified distributed traces rooted at `rivendell-forge-gateway` → backend services (with zero `/healthz`/`/readyz` spans), Loki receives correlated OTLP logs matching `infra/logs/gateway-*.log`, and default `infra/up.sh --no-build` runs cleanly with zero OTLP errors.
