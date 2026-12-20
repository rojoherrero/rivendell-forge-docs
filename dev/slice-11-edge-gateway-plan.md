# Slice 11 — Edge Gateway Evolution & First-Layer JWT AuthN

> **Status:** Planned (Draft — decisions to be locked via `/grill-me` + ADR before execution)  
> **Trigger:** Executed after Slices 7–10 (Microfrontends, `commissions`, `rivendell-forge-portal`, `treasury`) land and **before** building the Native Android App (Slice 12) and `procurement` (Slice 13), so mobile and future clients connect directly to an auth-aware, rate-limited, observable `:8080` perimeter — with room to attach an optional backend refactoring & coverage sweep across Slices 8–10 services.  
> **Initial Scope:** Evolve the single-origin `:8080` edge gateway (evaluating **Envoy**, **Custom `xcaddy`**, **Traefik**, or a **Custom Go Gateway**), move the **first JWT AuthN filter to the edge gateway**, add rate limiting and standardized edge error responses, preserve opt-in OpenTelemetry tracing and Slice 7 `/mf/*` caching headers, and optionally run a backend refactoring/coverage pass across `commissions` and `treasury`.

---

## 1. Why Slice 11 Is the Right Time

- **Ready before mobile (`rivendell-forge-android`):** Upgrading the perimeter right before Slice 12 ensures the Native Android App builds and tests directly against the real first-layer JWT AuthN, public `/v1/auth/register` & `/v1/auth/login` rate limits, and uniform `{code, message, request_id}` edge error contracts without rework.
- **Perimeter maturity:** After Slices 7–10, `:8080` fronts 5 backend services (`identity`, `smiths`, `materials`, `commissions`, `treasury`), public self-registration (`/v1/auth/register`), the Staff Console Host + `/mf/*` microfrontend remotes, and the Customer Portal (`rivendell-forge-portal`) — with clean route onboarding ready for Slice 13 (`procurement`) and Slice 14 (`lorekeeper`).
- **Clean separation of concerns:** Because Microfrontends landed earlier in Slice 7 on top of the baseline Caddy proxy, Slice 11 focuses strictly on upgrading the security and routing perimeter (`infra/`, gateway config/image) without mixing frontend federation churn.

---

## 2. Target Edge Gateway Architecture

```mermaid
flowchart TB
    Clients["Clients (http://localhost:8080)<br/>Staff Console + MFEs / Patron Portal / Future Android App (Slice 12)"] --> GW["Edge Gateway (:8080)<br/>(Envoy / xcaddy / Traefik / Go — TBD at 11.0)<br/>First-Layer JWT AuthN · Rate Limiting · X-Request-Id · OTel"]

    GW -. "Fetch & cache Ed25519 JWKS<br/>(/.well-known/jwks.json)" .-> Identity["Identity Service (Go :8081)"]
    GW -->|"/* (Staff Console Host)"| Web["rivendell-forge-web (:80)<br/>Static caddy:2-alpine"]
    GW -->|"/mf/* (MFE Remotes)"| MFs["Microfrontend Remotes (:80)<br/>no-cache remoteEntry.js · immutable assets"]
    GW -->|"/portal/* (Customer Portal)"| Portal["rivendell-forge-portal (:80)<br/>Static caddy:2-alpine"]
    GW -->|"/v1/* & /health/*"| Backends["Backend Microservices<br/>(identity, smiths, materials,<br/>commissions, treasury; + procurement/lorekeeper)"]
```

### Core Capabilities

1. **First-Layer JWT AuthN Filter:** Reject missing, malformed, expired, or invalid-signature Bearer tokens at `:8080` with `401 Unauthorized` before requests touch downstream services.
2. **Centralized Public-Route Whitelist:** Explicitly bypass edge JWT verification for `/health/*`, `/.well-known/jwks.json`, `/v1/auth/{register,login,refresh,logout}`, `/mf/*` remote bundles, and static Host/Portal assets.
3. **Edge Rate Limiting:** Protect public endpoints (especially `/v1/auth/register` and `/v1/auth/login`) with clean `429 Too Many Requests` responses.
4. **Uniform Error & Tracing Parity:** Preserve end-to-end `X-Request-Id` generation/forwarding, emit OpenAPI-aligned `{code, message, request_id}` JSON for edge `401`/`429`/`502`/`503` errors, and preserve opt-in OTLP/HTTP W3C `traceparent` root spans under `--profile observability` ([ADR 0012](../docs/adr/0012-opentelemetry-and-distributed-observability.md)) with silent no-op behavior in default mode.
5. **MFE Caching & Static Container Parity:** Preserve Slice 7 caching rules (`/mf/<remote>/remoteEntry.js` → `Cache-Control: no-cache`; `/mf/<remote>/assets/*` → `Cache-Control: public, max-age=31536000, immutable`), and keep `caddy:2-alpine` inside static Host, Remote, and Portal containers purely for static file serving.

---

## 3. Edge Gateway First-Layer JWT AuthN Investigation

> **Related ADRs:** [ADR 0003](../docs/adr/0003-auth-and-workforce-boundary.md), [ADR 0008](../docs/adr/0008-internal-grpc-boundary.md), [ADR 0009](../docs/adr/0009-web-ui-and-gateway-baseline.md), [ADR 0012](../docs/adr/0012-opentelemetry-and-distributed-observability.md)

### Motivation
Today the single-origin Caddy gateway (`infra/caddy/Caddyfile`, `:8080`) acts purely as a path-routing reverse proxy, leaving every backend service (`identity`, `smiths`, `materials`, `commissions`, `treasury`, and future services) to perform the first JWT check on incoming HTTP traffic. Moving the **first JWT AuthN filter to the edge gateway** enables:
- **Fail fast at the perimeter:** Missing, malformed, expired, or invalid-signature tokens return `401 Unauthorized` at `:8080` without touching downstream services or DB/gRPC resources.
- **Centralized edge AuthN policy:** Public route whitelisting (`/health/*`, `/.well-known/jwks.json`, `/v1/auth/{register,login,refresh,logout}`, `/mf/*`, Customer Portal & Host static assets) and uniform `401` error responses live in one place — alongside rate limiting on public endpoints such as `/v1/auth/register` and `/v1/auth/login`.
- **Clean AuthN vs. AuthZ split:** The gateway enforces coarse **Authentication (AuthN)**; microservices retain fine-grained **Authorization (AuthZ)** (`steward` / `master_smith` / `smith` / `patron` RBAC, self-or-steward resource checks, and domain invariants such as the last-active-steward guard).

### Core Architectural Fork: Defense-in-Depth vs. Full Edge Offload

| Dimension | Option A: Defense-in-Depth *(Edge Pre-Filter + Keep Service Verification)* | Option B: Full Edge Offload *(Strip `Authorization`, Inject `X-Auth-*` Headers)* |
| --- | --- | --- |
| **How it works** | Gateway verifies JWT signature/exp/iss/aud via `identity` JWKS, rejects invalid requests with `401`, and forwards `Authorization: Bearer <jwt>` untouched. Services still verify JWTs and enforce domain RBAC. | Gateway verifies JWT, **strips client-supplied `X-Auth-*` headers**, injects `X-Auth-Subject`, `X-Auth-Email`, `X-Auth-Roles`, and downstream services trust those headers without crypto/JWKS code. |
| **Spoofing risk** | **None** — every service independently verifies the Ed25519 signature. | **High unless backend ports are sealed** — direct host `ports:` mappings (`:8081`, `:8082`, `:8083`, etc.) must be removed so only the private Compose network can reach services. |
| **Internal gRPC (`:9093`, ADR 0008)** | **Works seamlessly** — service-to-service gRPC calls (e.g., `commissions` → `materials:9093`) bypass the HTTP gateway and still carry verified Bearer JWTs. | **Needs separate gRPC AuthN story** — internal gRPC bypasses the HTTP gateway, requiring forwarded JWTs on gRPC, mTLS, or a service mesh. |
| **Per-service boilerplate** | Each new polyglot service keeps a small JWKS verifier. | Zero JWKS/crypto code in future HTTP-only services. |
| **Direct Bruno/service testing** | Direct calls to `:8082`/`:8083` still enforce real auth. | All authenticated manual testing must route through `:8080`. |

### Gateway Candidate Comparison (Feeds into Slice 11.0)

| Candidate | JWT Verification Mechanism | Extra Hop to `identity`? | Key Trade-offs |
| --- | --- | --- | --- |
| **Envoy (`envoyproxy/envoy`)** | Built-in **`envoy.filters.http.jwt_authn`** fetching `identity:8081/.well-known/jwks.json` with local Ed25519 key caching; can forward JWT and/or extract claims to headers. | **No** (local JWKS cache) | Native `x-request-id`, OTel, gRPC & gRPC-Web, production circuit breaking; verbose static YAML and heavier container (~150 MB). |
| **Custom `xcaddy` (Go plugin)** | `caddy:2-builder` with a tiny Go HTTP middleware module (or `caddy-jwt`) verifying Ed25519 JWKS locally and emitting exact `{code, message, request_id}` `401` JSON. | **No** (local JWKS cache) | Keeps concise `Caddyfile`, native `{http.request.uuid}` & OTel, slim Go image; requires maintaining a small `xcaddy` build. |
| **Stock `caddy:2-alpine` (`forward_auth`)** | Built-in `forward_auth identity:8081 { uri /internal/auth/verify }` calling a stateless in-memory Ed25519 verify endpoint on `identity`. | **Yes** (fast local HTTP hop, zero DB) | Smallest config diff (no custom plugins); makes `identity` a synchronous runtime dependency on every protected edge request (departs from ADR 0003). |
| **Custom Go Gateway (`rivendell-forge-gateway`)** | ~150–200 LOC stdlib `httputil.ReverseProxy` + cached Ed25519 JWKS verifier. | **No** (local JWKS cache) | Zero proxy DSL, exact OpenAPI `401` JSON, ~10 MB `distroless` image; adds one more repo to maintain. |
| **Traefik** | YAML file provider (no `podman.socket`) + `ForwardAuth` middleware or community JWT plugin. | Depends on mode | Live visual routing dashboard & declarative middlewares; needs `ForwardAuth`/plugin for Ed25519 JWKS and lacks native UUID `X-Request-Id` generator. |

---

## 4. Open Design Decisions (To Lock via `/grill-me` + Slice 11 ADR)

Before starting implementation, align on five choices:

| Decision | Options | Initial Leaning |
| --- | --- | --- |
| **1. Edge Gateway Choice** | **A.** **Envoy** (native `jwt_authn` local Ed25519 JWKS, `x-request-id`, gRPC-Web, OTel, circuit breaking)<br/>**B.** Custom **`xcaddy`** (Go local JWKS/rate-limit plugins + concise `Caddyfile` + OTel/UUID)<br/>**C.** **Traefik** (YAML file provider + live dashboard + middlewares)<br/>**D.** Lightweight **Custom Go Gateway** (`httputil.ReverseProxy` + local JWKS) | Decide at Slice 11.0 alongside Decision #2 (`jwt_authn` makes **Envoy** or **`xcaddy`/Go** especially attractive for zero-hop local JWKS validation). |
| **2. Edge JWT AuthN Model** | **A.** **Defense-in-Depth** — gateway rejects invalid JWTs at `:8080` and forwards `Authorization: Bearer`; services keep local JWT verification & RBAC (works cleanly with internal gRPC `:9093`)<br/>**B.** **Full Edge Offload** — gateway strips `Authorization`, injects trusted `X-Auth-*` headers, seals backend host ports, and defines a separate internal gRPC auth mechanism | **Option A (Defense-in-Depth)** for zero header-spoofing risk and seamless internal gRPC compatibility (Section 3). |
| **3. Rate-Limiting Policy** | **A.** Targeted rate limits on public auth endpoints (`/v1/auth/register`, `/v1/auth/login`)<br/>**B.** Global per-IP / per-subject rate limits across `/v1/*` | **Option A** first (protects credential stuffing & signup spam with minimal noise during local dev/E2E testing), expandable later. |
| **4. Edge Error & Observability Parity** | Standardize `{code, message, request_id}` JSON for edge `401`/`429` responses and preserve opt-in OTel tracing (`--profile observability`) + optional gateway metrics/dashboard | Keep uniform OpenAPI error shape and silent no-op tracing when `--profile observability` is off (ADR 0012). |
| **5. Optional Post-Slice-10 Backend Sweep** | Keep Slice 11 focused purely on Edge Gateway, or attach a **second backend refactoring & coverage pass** across Slices 8–10 services (`commissions`, `treasury`)? | Keep Edge Gateway (`11.1–11.3`) as the core track; decide at Slice 11.0 whether a backend refactoring sweep (`11.4`) is needed. |

---

## 5. Proposed Incremental Execution Plan

### Slice 11.0 — Alignment, ADR & Spec
- [ ] Run `/grill-me` to lock Decisions #1–#5 above (gateway choice, Defense-in-Depth vs. Full Offload, zero-hop local JWKS vs. `forward_auth`, exact public-route bypass list, rate-limit thresholds, standardized `401`/`429` JSON error format, and optional backend sweep).
- [ ] Author and accept a dedicated **Slice 11 ADR — Edge Gateway Evolution & First-Layer JWT AuthN** (updating/superseding the gateway section of [ADR 0009](../docs/adr/0009-web-ui-and-gateway-baseline.md) and clarifying [ADR 0003](../docs/adr/0003-auth-and-workforce-boundary.md)).
- [ ] Author `specs/011-edge-gateway.md` defining routing table (including `/mf/*`), edge JWT filter & public-route bypass rules, rate limiting, error response contracts, OTel tracing behavior, and acceptance criteria.

### Slice 11.1 — Gateway Implementation & Routing Parity
- [ ] Implement the chosen gateway upgrade in `infra/` and `infra/compose.yml` (or dedicated repo if Custom Go Gateway is selected).
- [ ] Preserve single-origin `:8080` routing for all 5 existing backend services (`/v1/*`), `/health/*`, `/mf/*` microfrontend remotes (preserving `no-cache` on `remoteEntry.js` and `immutable` on hashed assets), `rivendell-forge-portal`, and `/*` → `web:80`.
- [ ] Wire `X-Request-Id` generation/propagation, structured gateway JSON logs, opt-in OTLP/HTTP tracing under `--profile observability`, and any chosen metrics/dashboard endpoint.

### Slice 11.2 — First-Layer JWT AuthN Filter & Rate Limiting
- [ ] Configure the first-layer Ed25519 JWKS JWT AuthN filter on protected `/v1/*` routes, whitelisting `/health/*`, `/.well-known/jwks.json`, `/v1/auth/{register,login,refresh,logout}`, `/mf/*`, and static UI assets.
- [ ] Add rate-limiting rules on public auth endpoints and standardize edge `401`/`429` JSON payloads (`{code, message, request_id}`).
- [ ] Add automated verification (integration/smoke script) proving missing/expired/tampered JWTs fail fast at `:8080` with `401` without hitting downstream services, while valid tokens and whitelisted public routes pass cleanly.

### Slice 11.3 — Full-Stack E2E Verification & Closeout
- [ ] Verify Staff Console Host + `/mf/*` remotes + Customer Portal (`rivendell-forge-portal`) + Bruno collections + opt-in Grafana LGTM unified trace waterfalls pass 100% green on `http://localhost:8080`, ready for Slice 12 (`rivendell-forge-android`).
- [ ] Update `AGENTS.md`, `README.md`, `infra/README.md`, `specs/`, and `docs/retrospectives.md`; check off Slice 11 in `dev/roadmap.md` and remove `dev/slice-11-edge-gateway-plan.md`.
- [ ] *(Optional — decide at Slice 11.0)* Run a second backend code-quality & coverage sweep across Slices 8–10 services (`commissions`, `treasury`).
