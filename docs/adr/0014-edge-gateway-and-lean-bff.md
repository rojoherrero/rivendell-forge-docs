# ADR 0014: Unified Rust Edge Gateway and Lean BFF

- **Status:** Accepted
- **Date:** 2026-12-25
- **Amends:** [ADR 0009](0009-web-ui-and-gateway-baseline.md) (supersedes the Caddy `:8080` reverse-proxy section), [ADR 0003](0003-auth-and-workforce-boundary.md) (adds Defense-in-Depth edge JWT pre-verification and browser BFF token handling), [ADR 0011](0011-config-and-secrets-vault.md) (adds `secret/forge/gateway` `session_key`), [ADR 0012](0012-opentelemetry-and-distributed-observability.md) (replaces Caddy OTel tracing with native Rust `rivendell-forge-gateway` OTLP/HTTP root spans & logs)

## Context

Through Slices 3–8, the single-origin `:8080` perimeter used stock `caddy:2-alpine` (`infra/caddy/Caddyfile`) purely as a path reverse proxy. That kept early slices simple, but leaves three gaps before opening the Forge to public self-registration, the Customer Portal (Slice 11), `treasury` (Slice 12), and the Native Android App (Slice 13):

1. **Browser token exposure:** `rivendell-forge-web` stores `refresh_token` in browser `sessionStorage` and runs a JS single-flight refresh loop, exposing refresh tokens to XSS.
2. **No perimeter AuthN or rate limiting:** Unauthenticated or malformed requests to `/v1/*` reach downstream microservices (`identity`, `smiths`, `materials`, `commissions`), and public login/registration endpoints lack edge rate limiting and uniform edge error contracts.
3. **Chattiness on shared shell metadata:** The Staff Console polls 4 separate `/health/*` endpoints on a timer.

## Decision

### 1. Unified Edge Gateway + Lean BFF in Rust (`rivendell-forge-gateway`)
- Replace Caddy at `:8080` with a dedicated SHA-256 polyrepo **`rivendell-forge-gateway`** (per [ADR 0002](0002-polyrepo-and-contracts.md)) written in **Rust** (`tokio` + `axum` + `reqwest`/`hyper` + `rustls`, static `musl` binary on `distroless/static-debian12:nonroot`, ~10 MB, zero OpenSSL) following [ADR 0005](0005-service-internal-architecture.md) and [ADR 0007](0007-rust-service-stack-and-testing.md).
- Combining the single-origin reverse proxy and the Lean Token-Handler BFF into one edge binary avoids an extra internal network hop, balances the backend fleet (**2 Go / 2 Rust / 1 Swift 6**), and preserves Slice 7/8 `/mf/*` streaming/caching semantics (`no-cache` on entrypoints, `immutable` on hashed assets & `.wasm`).

### 2. Token-Handler BFF with Stateless AEAD `HttpOnly` Cookies
- Browser clients (`rivendell-forge-web`, all `/mf/*` remotes via `forge_shell/*` / `ForgeShellBridge`, and future `rivendell-forge-portal`) never store or read JWTs or refresh tokens in JS/WASM or `sessionStorage`.
- Introduce dedicated browser BFF endpoints while keeping `/v1/auth/*` untouched for non-browser clients (Bruno, future Slice 13 Android App):
  - `POST /bff/auth/login` — calls `identity:8081/v1/auth/login`, fetches `GET /v1/auth/me`, seals `{access_token, refresh_token}` in an **AES-256-GCM AEAD-encrypted cookie** (`forge_session`), and returns `{ user }` with zero raw tokens in the JSON body.
  - `GET /bff/auth/session` — decrypts `forge_session`, performs transparent server-side refresh if the access token is expired or near expiry (emitting an updated `Set-Cookie`), fetches `GET /v1/auth/me`, and returns `{ user }` (or `401` + clears invalid cookie).
  - `POST /bff/auth/logout` — decrypts `forge_session`, calls `identity:8081/v1/auth/logout` to revoke the refresh token (best-effort), clears `forge_session` (`Max-Age=0`), and returns `204 No Content`.
  - `GET /bff/health` — concurrently probes `identity`, `smiths`, `materials`, and `commissions` `/readyz` endpoints with a short timeout and returns a single aggregated health payload (keeping `/health/*` routes proxied for CLI/scripts).
- **Cookie security & zero extra infra:**
  - `forge_session` uses `HttpOnly; SameSite=Lax; Path=/` (`Secure` configurable via YAML: `false` for local HTTP `localhost:8080`, `true` for HTTPS).
  - Encrypted with a persistent 256-bit key managed by **OpenBao** (`secret/forge/gateway` → `/run/secrets/session_key`, `0400`, UID `65532`) via `SESSION_KEY_FILE` (zero Redis/Valkey container required; sessions survive gateway restarts and honour immediate refresh-token revocation in `identity`).
  - Concurrent requests carrying an expired access token share an in-process **single-flight refresh lock** keyed by a SHA-256 digest of the refresh token so `identity` refresh-token rotation never races.

### 3. Defense-in-Depth First-Layer JWT AuthN & Upstream Hygiene
- For every protected `/v1/*` request:
  - **Bearer mode (Bruno / Slice 13 Android / CLI):** Verify the Ed25519 JWT locally using a cached `identity:8081/.well-known/jwks.json` verifier (with rate-limited refresh on unknown `kid`/invalid signature) and forward `Authorization: Bearer <jwt>` untouched.
  - **Cookie mode (Browser BFF):** Enforce stateless CSRF validation on mutations, decrypt `forge_session`, verify/refresh the Ed25519 JWT locally, **strip the `Cookie` header** so BFF cookies never leak downstream, and inject `Authorization: Bearer <access_token>`.
  - **Missing/invalid auth:** Reject immediately at `:8080` with `401 Unauthorized` and uniform `{code, message, request_id}` JSON without contacting downstream services.
- Microservices retain local Ed25519 JWT verification and fine-grained RBAC (`steward`, `master_smith`, `smith`, `patron`), ensuring zero header-spoofing risk and seamless compatibility with internal gRPC (`commissions` → `materials:9093`, [ADR 0008](0008-internal-grpc-boundary.md)).

### 4. Stateless CSRF Defense & Targeted Rate Limiting
- **CSRF defense (cookie-authenticated `POST`/`PUT`/`PATCH`/`DELETE` only):**
  1. `SameSite=Lax` cookie attribute.
  2. Required custom header `X-Forge-CSRF: 1` (sent automatically by `rivendell-forge-web` and inherited transparently by all MFEs).
  3. Validation of `Origin` (against configured `allowed_origins`) and `Sec-Fetch-Site` (`same-origin` or `none` when present).
  4. Requests authenticated via `Authorization: Bearer` (without cookie auth) bypass CSRF checks.
- **Rate limiting:** Per-IP token-bucket limiter on public auth endpoints (`/v1/auth/login`, `/v1/auth/register`, `/bff/auth/login`, `/bff/auth/register`) returning `429 Too Many Requests` with `Retry-After` and uniform `{code: "rate_limited", message, request_id}` JSON.

### 5. TLS Boundary, Configuration, Secrets & Observability Parity
- **TLS boundary:** Runs plain HTTP on local loopback (`http://localhost:8080`, `session.cookie_secure: false`, `server.trust_proxy_headers: false`). For HTTPS deployments behind an external TLS-terminating ingress/LB (e.g., K8s Gateway/`cert-manager`, cloud ALB, CDN), operators enable `session.cookie_secure: true`, `server.trust_proxy_headers: true` (honouring `X-Forwarded-For` / `X-Forwarded-Proto`), and HTTPS `csrf.allowed_origins`. Optional direct `rustls` cert/key termination remains straightforward to add later if ever needed.
- Follows [ADR 0011](0011-config-and-secrets-vault.md) (`config/default.yaml` + `CONFIG_FILE` overlay → env vars → `SESSION_KEY_FILE`, fail-fast if missing) and [ADR 0012](0012-opentelemetry-and-distributed-observability.md) (`X-Request-Id` generation/forwarding, daily UTC JSONL logs in `LOG_DIR` with `trace_id`/`span_id`, opt-in pure-Rust OTLP/HTTP traces & logs propagating W3C `traceparent`/`tracestate` upstream, silent no-op when `OTEL_EXPORTER_OTLP_ENDPOINT` is unset).

## Consequences

- **Positive:** Eliminates browser `sessionStorage` token storage and JS refresh loops; requires zero code changes in `mf-inventory`, `mf-workforce`, and `mf-commerce`; blocks invalid JWTs and auth brute-force at the `:8080` perimeter; cuts gateway container footprint from ~47 MB (`caddy:2-alpine`) to ~10 MB (`distroless` static `musl`); unifies backend/edge observability and config conventions.
- **Trade-off:** Adds one small Rust repository (`rivendell-forge-gateway`) to maintain, and browser sessions rely on `identity` for refresh-token revocation while access tokens remain valid for their short TTL (15m).
- **Future alignment:** Slice 11 (`rivendell-forge-portal` + `/v1/auth/register`) adds `/bff/auth/register` and `/portal/*` routing cleanly; Slice 13 (`rivendell-forge-android`) connects directly to `/v1/*` with Bearer JWTs and benefits immediately from edge JWKS AuthN and rate limiting.
