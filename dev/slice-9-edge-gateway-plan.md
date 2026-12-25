# Slice 9 — Unified Rust Edge Gateway & Lean BFF (`rivendell-forge-gateway`) Plan

> **Status:** In Progress — Slice 9.0 Locked ([ADR 0014](../docs/adr/0014-edge-gateway-and-lean-bff.md) & [Spec 009](../specs/009-edge-gateway-bff.md))  
> **Trigger:** Executed right after Slice 8 (`commissions` + `rivendell-forge-mf-commerce`) and before Slice 10 (General Review & Refactoring), Slice 11 (`rivendell-forge-portal` + `/v1/auth/register`), Slice 12 (`treasury`), and Slice 13 (`rivendell-forge-android`).

---

## 1. Locked Design Decisions (Confirmed 2026-12-25)

| # | Decision | Locked Choice |
| --- | --- | --- |
| **1** | **Topology** | **Unified Edge Gateway + Lean BFF** (`rivendell-forge-gateway`) replacing Caddy at `:8080` — single binary, zero extra hop. |
| **2** | **BFF Scope** | **Token-Handler BFF + selective light aggregation** (`HttpOnly` cookies, server-side single-flight refresh, first-layer Ed25519 JWKS AuthN, CSRF defense, rate limiting, uniform edge errors, plus `GET /bff/health`). |
| **3** | **Language & Runtime** | **Rust** (`tokio` + `axum` + `reqwest` + `rustls` + `aes-gcm` + `jsonwebtoken`, static `musl` → `distroless/static-debian12:nonroot`, ~10 MB, zero OpenSSL) — balances backend fleet **2 Go / 2 Rust / 1 Swift**. |
| **4** | **Session Storage** | **Stateless AES-256-GCM AEAD `HttpOnly` cookie (`forge_session`)** encrypted with a persistent 256-bit key from OpenBao (`secret/forge/gateway` → `/run/secrets/session_key`, zero Redis/Valkey). |
| **5** | **Edge AuthN Model** | **Defense-in-Depth** — gateway validates Ed25519 JWT locally via cached JWKS and forwards `Authorization: Bearer` upstream (stripping `Cookie`); services keep local JWT verification & RBAC (seamless internal gRPC `:9093`). |
| **6** | **Auth Endpoint Split** | Dedicated **`/bff/auth/{login,logout,session}`** (zero raw tokens in browser JSON) while keeping **`/v1/auth/*`** untouched for Bruno & Slice 13 Android. |
| **7** | **CSRF Defense** | **Stateless:** `SameSite=Lax` + `Origin`/`Sec-Fetch-Site` check + required `X-Forge-CSRF: 1` header on cookie-authenticated mutations (Bearer clients bypass CSRF). |
| **8** | **Repository Topology** | Dedicated SHA-256 polyrepo **`rivendell-forge-gateway`** (per ADR 0002). |

---

## 2. Target Edge Architecture

```mermaid
flowchart TB
    Browser["Browser Clients (http://localhost:8080)<br/>Staff Console + 3 MFEs · Future Portal (Slice 11)<br/>HttpOnly forge_session cookie + X-Forge-CSRF: 1"] --> GW
    Mobile["Non-Browser Clients<br/>Bruno · Future Android App (Slice 13)<br/>Authorization: Bearer JWT"] --> GW

    GW["rivendell-forge-gateway (Rust :8080)<br/>AES-256-GCM BFF · Single-Flight Refresh · Ed25519 JWKS AuthN<br/>CSRF · Rate Limit · /bff/health · X-Request-Id · OTel"]

    GW -. "Fetch & cache JWKS + refresh/login/logout" .-> ID["identity (Go :8081)"]
    GW -->|"/* (Host SPA)"| Web["rivendell-forge-web (:8080)<br/>static-web-server"]
    GW -->|"/mf/* (MFE Remotes)"| MFs["mf-inventory · mf-workforce · mf-commerce (:8080)<br/>static-web-server (headers preserved)"]
    GW -->|"/v1/* (Bearer JWT, Cookie stripped)"| Backends["identity · smiths · materials · commissions"]
    GW -. "SESSION_KEY_FILE (/run/secrets/session_key)" .-> Vault["OpenBao tmpfs"]
```

---

## 3. Execution Plan

### Wave 0 — Alignment, Specs & Repo Bootstrap
- [x] Author & accept [ADR 0014](../docs/adr/0014-edge-gateway-and-lean-bff.md) and [Spec 009](../specs/009-edge-gateway-bff.md).
- [x] Bootstrap SHA-256 polyrepo **`rivendell-forge-gateway`** (local + GitHub `rojoherrero/rivendell-forge-gateway`).

### Wave 1 — Parallel Implementation
- **Stream A (`rivendell-forge-docs/infra/`):**
  - [ ] Add OpenBao policy `infra/openbao/policies/gateway.hcl`, one-shot agent `infra/openbao/agent/gateway.hcl`, and seed 32-byte `secret/forge/gateway` (`session_key`) in `infra/openbao/init.sh`.
  - [ ] Add `infra/config/gateway.yaml`, wire `gateway` Rust build + `secrets_gateway` `tmpfs` + `OTEL_*` + `--healthcheck` in `infra/compose.yml`, update `infra/up.sh` & `infra/down.sh`, and remove obsolete `infra/caddy/`.
- **Stream B (`rivendell-forge-gateway`, Rust):**
  - [ ] Hexagonal Rust service (`config/`, `domain/`, `app/`, `observability/`, `adapter/{crypto,jwks,identity,proxy,http}/`) with ≤ 350 LOC/file, ≥ 80% pure prod line coverage (`cargo llvm-cov`), `clippy -D warnings`, `fmt`, and `distroless` static `musl` `Containerfile`.
- **Stream C (`rivendell-forge-web`, Host App Shell):**
  - [ ] Migrate `src/api/client.ts`, `src/auth/AuthContext.tsx`, and `src/components/Layout.tsx` to BFF cookie auth (`/bff/auth/*`, `X-Forge-CSRF: 1`, `GET /bff/health`), remove all `sessionStorage` token code, update tests (`≥ 95%` lines), and verify `typecheck`, `lint`, `coverage`, `build`, `build-image`.

### Wave 2 — Full-Stack E2E, Observability & Closeout
- [ ] Verify full-stack `infra/up.sh --observability --reset` on `http://localhost:8080` (cookie BFF login/session/refresh/logout, CSRF `403`, edge JWKS `401`, rate limit `429`, Bearer passthrough, `/bff/health`, `/mf/*` headers & stop/restart isolation, unified Tempo waterfalls & Loki logs, and clean default no-op mode `infra/up.sh --no-build`).
- [ ] Update `README.md`, `infra/README.md`, `specs/009-edge-gateway-bff.md`, `dev/roadmap.md`, `docs/retrospectives.md`, and per-repo `dev/work-log.md`; pause for user review before plan cleanup & commit/push.
