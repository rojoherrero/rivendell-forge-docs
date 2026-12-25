# Edge Gateway + Lean BFF — TLS & Performance Trade-Offs

> **Context:** Notes captured during Slice 9.0 design alignment for replacing `caddy:2-alpine` (`:8080`) with the unified Rust Edge Gateway + Token-Handler BFF (`rivendell-forge-gateway`, [ADR 0014](../docs/adr/0014-edge-gateway-and-lean-bff.md), [Spec 009](../specs/009-edge-gateway-bff.md)).

---

## 1. Performance Comparison (Caddy Reverse Proxy vs. Unified Rust Gateway + BFF)

| Dimension | Net Impact | Details |
| --- | --- | --- |
| **Memory & OCI image size** | **Improved (leaner)** | Drops from `caddy:2-alpine` (~47 MB image, ~25–35 MB RSS RAM) to a static Rust `musl` binary on `distroless/static-debian12:nonroot` (**~10 MB image, ~6–12 MB RSS RAM**, zero GC pauses). Stateless AES-256-GCM cookies avoid adding a Redis/Valkey container. |
| **Browser roundtrips (UX)** | **Faster** | • Expired access-token refresh drops from **3 browser roundtrips** (`401` → JS `/v1/auth/refresh` → retry) to **1 roundtrip** via inline server-side single-flight refresh.<br>• Staff Console health polling drops from **4 browser requests** every 30s to **1** (`GET /bff/health` probing all 4 backends concurrently). |
| **Invalid / unauthenticated traffic** | **Much faster (fail-fast)** | Missing, malformed, expired, or tampered JWTs and rate-limited auth bursts are rejected in **< 0.2 ms** at `:8080` without touching downstream services, DB pools, or internal gRPC. |
| **Happy-path `/v1/*` latency** | **~0.1 ms added (imperceptible)** | AES-256-GCM cookie decryption (~3 µs on ~700 B) + local cached Ed25519 JWKS verification (~70 µs) adds ~0.1 ms on top of 1–10 ms backend/DB latency. |
| **Static & large `.wasm` assets** | **Parity** | Streaming upstream responses chunk-by-chunk (`Body::from_stream`) streams large assets (e.g., 7.7 MB Go WASM) with constant memory rather than buffering full payloads. |
| **First container build time** | **Slower once** | Cold Rust `musl` release compilation takes ~60–90s (vs. pulling prebuilt Caddy). Mitigated by dependency-layer caching in `Containerfile` (matching `rivendell-forge-smiths`). |

---

## 2. Pros & Cons Summary

### Pros
- **Stronger browser security:** Eliminates `refresh_token` in browser `sessionStorage` (XSS-exposed) and keeps JWTs inside AES-256-GCM `HttpOnly; SameSite=Lax` cookies backed by an OpenBao-persisted 256-bit `session_key`.
- **Zero MFE rewrites:** `mf-inventory`, `mf-workforce`, and `mf-commerce` already route requests through `forge_shell/api` and `ForgeShellBridge.authorizedFetch`, so migrating the Host to cookie sessions requires zero changes in remote repos.
- **Dual-client perimeter:** Browser clients use `HttpOnly` cookies (`/bff/auth/*`) while non-browser clients (Bruno, future Slice 13 Android App) keep using `Authorization: Bearer <jwt>` (`/v1/auth/*`), both validated locally at the edge via cached Ed25519 JWKS.
- **Smaller runtime footprint & unified platform standards:** ~10 MB rootless `distroless` image using the exact same ADR 0011 YAML/OpenBao config and ADR 0012 pure-Rust OTel OTLP/HTTP observability patterns as `rivendell-forge-smiths`.
- **High learning value:** Hands-on implementation of AEAD cookies, single-flight token rotation, stateless CSRF protection, JWKS caching, streaming reverse proxy, token-bucket rate limiting, and OTel root tracing in clean, hexagonal Rust.

### Cons / Trade-Offs
- **One additional Rust repo to maintain** (`rivendell-forge-gateway`) instead of a 75-line `Caddyfile`.
- **No built-in ACME / auto-HTTPS out of the box** (unlike Caddy); see TLS management options below.
- **Short access-token revocation window on stateless cookies:** Logout immediately clears the browser cookie and revokes the refresh token in `identity`, while a copied access token remains valid until its short 15-minute `exp` (same stateless JWT trade-off as ADR 0003).
- **Initial cold Rust `musl` compile time** on first build or `Cargo.lock` updates.

---

## 3. TLS Management Strategy

1. **Local Development (`http://localhost:8080`):**
   - Plain HTTP on loopback with `session.cookie_secure: false` and `server.trust_proxy_headers: false` in `infra/config/gateway.yaml`.
   - Modern browsers treat `localhost` as a secure context, so `HttpOnly; SameSite=Lax` cookies, WebAssembly streaming, and CSRF checks work cleanly without self-signed certificate warnings.
2. **Staging / Production — Ingress TLS Termination *(Recommended Pattern)*:**
   - Terminate public HTTPS + HTTP/3 + automated ACME certificate renewal at an external ingress/load balancer (Kubernetes Gateway API / Ingress + `cert-manager`, cloud ALB, or CDN) forwarding to `rivendell-forge-gateway:8080`.
   - Enable `session.cookie_secure: true`, `server.trust_proxy_headers: true` (for accurate `X-Forwarded-For` rate limiting & `X-Forwarded-Proto`), and `csrf.allowed_origins: ["https://forge.example.com"]` in config.
3. **Standalone VM / Optional Local HTTPS *(Future Option)*:**
   - Because `rivendell-forge-gateway` uses pure-Rust `rustls`, optional native TLS (`tls.cert_file` / `tls.key_file` via `axum-server`, backed by `mkcert` or OpenBao's PKI engine) can be added later in ~30 LOC with zero OpenSSL dependency if ever desired.
