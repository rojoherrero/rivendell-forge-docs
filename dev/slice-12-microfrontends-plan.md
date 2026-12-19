# Slice 12 — Refactoring Round 2 & Microfrontends Evolution

> **Status:** Planned (Draft — decisions to be locked via `/grill-me` + ADR before execution)  
> **Trigger:** Executed after Slices 7–11 (`commissions`, `rivendell-forge-portal`, `treasury`, `rivendell-forge-android`, `procurement`) land, when `rivendell-forge-web` (Staff Console) spans 6 bounded contexts alongside the separate Customer Portal and merits a second architectural refactoring pass.  
> **Initial Scope:** (1) Evolve the **edge gateway** (evaluate **Envoy**, **Custom `xcaddy`**, **Traefik**, or a **custom Go gateway** — including moving the **first JWT AuthN filter to the gateway**, detailed in Section 3 below), and (2) evolve `rivendell-forge-web` from a modular SPA into a **Microfrontends (MFE)** architecture — with room to attach a post-Slice-11 backend refactoring/coverage pass if needed.

---

## 1. Why Slice 12 Is the Right Time

- **Right scale:** After Slices 7–11, the Staff Console covers 6 distinct bounded contexts (`identity`, `smiths`, `materials`, `commissions`, `treasury`, `procurement`) alongside the customer-facing `rivendell-forge-portal` and native Android client `rivendell-forge-android`. Splitting earlier would be premature overhead; splitting here solves real bundle, ownership, and independent-release boundaries.
- **Prepared seams:** Slice 4.1 already refactored `rivendell-forge-web` into self-contained `src/features/<domain>/` modules with thin `src/pages/` orchestrators and shared `src/components/{ModalShell,DrawerShell,Badges}` primitives — giving us clean migration seams instead of a rewrite.
- **Backend parity:** Mirrors the polyrepo microservice philosophy ([ADR 0002](../docs/adr/0002-polyrepo-and-contracts.md)): each domain UI can build, test (`make coverage`), version, and deploy its own slim OCI container independently while preserving a cohesive **Dark Elven Twilight Forge** UX.

---

## 2. Target Architecture (Runtime Module Federation)

```mermaid
flowchart TB
    Browser["Browser (http://localhost:8080)"] --> GW["Edge Gateway (:8080)<br/>(Envoy / xcaddy / Traefik — TBD at 12.0)"]

    GW -->|"/* (SPA shell)"| Host["App Shell / Host (:80)<br/>Router, Auth, Toast, QueryClient, Sidebar"]
    GW -->|"/mf/workforce/*"| MF1["Remote: Workforce<br/>(Identities + Smiths)"]
    GW -->|"/mf/inventory/*"| MF2["Remote: Inventory<br/>(Materials + Procurement)"]
    GW -->|"/mf/commerce/*"| MF3["Remote: Commerce<br/>(Commissions + Treasury)"]
    GW -->|"/v1/* & /health/*"| Backends["Backend Microservices<br/>(Go / Rust / Swift)"]

    Host -. "Runtime ESM remoteEntry.js<br/>+ shared singletons" .-> MF1
    Host -. "Runtime ESM remoteEntry.js<br/>+ shared singletons" .-> MF2
    Host -. "Runtime ESM remoteEntry.js<br/>+ shared singletons" .-> MF3
```

### Core Technical Pillars

1. **Composition Mechanism — `@module-federation/vite` (Runtime ESM Federation):**
   - Native fit for our Vite + React 19 + TypeScript stack.
   - Remotes are loaded lazily at runtime via `/mf/<remote>/remoteEntry.js` behind the single-origin gateway (`:8080`) — zero CORS hacks and true independent container deploys (rebuilding a remote requires zero rebuild of the Host).
2. **Host (App Shell) Responsibilities:**
   - Top-level routing (`/login`, `/me`, lazy-mounted remote routes), navigation sidebar, and live service/remote health pill.
   - Owns the **single** `AuthProvider`, **single** `ToastProvider`, **single** `QueryClientProvider`, and the **single-flight `401` refresh-token rotation middleware**.
   - Wraps every mounted remote in `<RemoteErrorBoundary>` + `<Suspense>` so a crashed or offline remote container renders a graceful degraded panel (*"Materials Vault temporarily unavailable — Retry"*) instead of white-screening the Forge.
3. **Shared Singletons & Shell Contract:**
   - **Shared singletons:** `react`, `react-dom`, `react-router-dom`, `@tanstack/react-query` — guarantees one React tree, shared navigation context, and shared query cache (so cross-domain cache invalidations like `identities` → `["smiths"]` continue to work transparently).
   - **Auth & API rule:** Remotes **never** read `sessionStorage` or run independent refresh loops. They consume the Host's shared auth middleware/client factory (e.g., exposed via `forge_shell/api-auth`) while generating their own domain OpenAPI types (`openapi-typescript`) from `rivendell-forge-docs/openapi/`.
   - **Shared UI & Theme Contract:** Dark Elven Twilight Forge Tailwind v4 design tokens (`forge-*`, `mithril-*`, `ember-*`, `lorien-*`, `crimson-*`) and primitives (`ModalShell`, `DrawerShell`, `Badges`) are shared so visual identity stays uniform across all remotes without CSS reset collisions.
4. **Edge Gateway Evolution, First-Layer JWT AuthN & Caching Rules (Decision Deferred to 12.0):**
   - Regardless of gateway choice, serve `/mf/<remote>/remoteEntry.js` with `Cache-Control: no-cache` (immediate pickup of new remote deploys) and `/mf/<remote>/assets/*` (content-hashed JS/CSS) with `Cache-Control: public, max-age=31536000, immutable`, preserve end-to-end `X-Request-Id` and W3C `traceparent` propagation, keep routing to `rivendell-forge-portal`, and keep `caddy:2-alpine` inside static Host & Remote containers purely for static file serving.
   - Move the first JWT AuthN check to `:8080` so invalid/expired/missing tokens fail fast with `401` on protected `/v1/*` routes while public routes bypass verification (see full investigation & gateway trade-offs in **Section 3** below).
5. **Containerized Dev & Testing Parity (ADR 0009):**
   - Every remote keeps containerized Node 22 `Makefile` targets (`make install`, `make gen-api`, `make typecheck`, `make lint`, `make coverage`, `make build`, `make dev`, `make build-image`).
   - Each remote includes a lightweight **standalone dev/test harness** mocking the Shell SDK (`Auth`, `Toast`, `QueryClient`) so developers and AI agents can develop and unit-test a remote in isolation without spinning up the full stack.

---

## 3. Edge Gateway First-Layer JWT AuthN Investigation

> **Related ADRs:** [ADR 0003](../docs/adr/0003-auth-and-workforce-boundary.md), [ADR 0008](../docs/adr/0008-internal-grpc-boundary.md), [ADR 0009](../docs/adr/0009-web-ui-and-gateway-baseline.md)

### Motivation
Today the single-origin Caddy gateway (`infra/caddy/Caddyfile`, `:8080`) acts purely as a path-routing reverse proxy, leaving every backend service (`identity`, `smiths`, `materials`, and Slices 6–9 services) to perform the first JWT check on incoming HTTP traffic. Moving the **first JWT AuthN filter to the edge gateway** enables:
- **Fail fast at the perimeter:** Missing, malformed, expired, or invalid-signature tokens return `401 Unauthorized` at `:8080` without touching downstream services or DB/gRPC resources.
- **Centralized edge AuthN policy:** Public route whitelisting (`/health/*`, `/.well-known/jwks.json`, `/v1/auth/{register,login,refresh,logout}`, `/mf/*`, Customer Portal & SPA static assets) and uniform `401` error responses live in one place — alongside rate limiting on public endpoints such as `/v1/auth/register` and `/v1/auth/login`.
- **Clean AuthN vs. AuthZ split:** The gateway enforces coarse **Authentication (AuthN)**; microservices retain fine-grained **Authorization (AuthZ)** (`steward` / `master_smith` / `smith` / `patron` RBAC, self-or-steward resource checks, and domain invariants such as the last-active-steward guard).

### Core Architectural Fork: Defense-in-Depth vs. Full Edge Offload

| Dimension | Option A: Defense-in-Depth *(Edge Pre-Filter + Keep Service Verification)* | Option B: Full Edge Offload *(Strip `Authorization`, Inject `X-Auth-*` Headers)* |
| --- | --- | --- |
| **How it works** | Gateway verifies JWT signature/exp/iss/aud via `identity` JWKS, rejects invalid requests with `401`, and forwards `Authorization: Bearer <jwt>` untouched. Services still verify JWTs and enforce domain RBAC. | Gateway verifies JWT, **strips client-supplied `X-Auth-*` headers**, injects `X-Auth-Subject`, `X-Auth-Email`, `X-Auth-Roles`, and downstream services trust those headers without crypto/JWKS code. |
| **Spoofing risk** | **None** — every service independently verifies the Ed25519 signature. | **High unless backend ports are sealed** — direct host `ports:` mappings (`:8081`, `:8082`, `:8083`, etc.) must be removed so only the private Compose network can reach services. |
| **Internal gRPC (`:9093`, ADR 0008)** | **Works seamlessly** — service-to-service gRPC calls (e.g., `commissions` → `materials:9093`) bypass the HTTP gateway and still carry verified Bearer JWTs. | **Needs separate gRPC AuthN story** — internal gRPC bypasses the HTTP gateway, requiring forwarded JWTs on gRPC, mTLS, or a service mesh. |
| **Per-service boilerplate** | Each new polyglot service keeps a small JWKS verifier. | Zero JWKS/crypto code in future HTTP-only services. |
| **Direct Bruno/service testing** | Direct calls to `:8082`/`:8083` still enforce real auth. | All authenticated manual testing must route through `:8080`. |

### Gateway Candidate Comparison (Feeds into Slice 12.0)

| Candidate | JWT Verification Mechanism | Extra Hop to `identity`? | Key Trade-offs |
| --- | --- | --- | --- |
| **Envoy (`envoyproxy/envoy`)** | Built-in **`envoy.filters.http.jwt_authn`** fetching `identity:8081/.well-known/jwks.json` with local Ed25519 key caching; can forward JWT and/or extract claims to headers. | **No** (local JWKS cache) | Native `x-request-id`, OTel, gRPC & gRPC-Web, production circuit breaking; verbose static YAML and heavier container (~150 MB). |
| **Custom `xcaddy` (Go plugin)** | `caddy:2-builder` with a tiny Go HTTP middleware module (or `caddy-jwt`) verifying Ed25519 JWKS locally and emitting exact `{code, message, request_id}` `401` JSON. | **No** (local JWKS cache) | Keeps concise `Caddyfile`, native `{http.request.uuid}` & OTel, slim Go image; requires maintaining a small `xcaddy` build. |
| **Stock `caddy:2-alpine` (`forward_auth`)** | Built-in `forward_auth identity:8081 { uri /internal/auth/verify }` calling a stateless in-memory Ed25519 verify endpoint on `identity`. | **Yes** (fast local HTTP hop, zero DB) | Smallest config diff (no custom plugins); makes `identity` a synchronous runtime dependency on every protected edge request (departs from ADR 0003). |
| **Custom Go Gateway (`rivendell-forge-gateway`)** | ~150–200 LOC stdlib `httputil.ReverseProxy` + cached Ed25519 JWKS verifier. | **No** (local JWKS cache) | Zero proxy DSL, exact OpenAPI `401` JSON, ~10 MB `distroless` image; adds one more repo to maintain. |
| **Traefik** | YAML file provider (no `podman.socket`) + `ForwardAuth` middleware or community JWT plugin. | Depends on mode | Live visual routing dashboard & declarative middlewares; needs `ForwardAuth`/plugin for Ed25519 JWKS and lacks native UUID `X-Request-Id` generator. |

---

## 4. Open Design Decisions (To Lock via `/grill-me` + Slice 12 ADR)

Before starting implementation, align on six choices:

| Decision | Options | Initial Leaning |
| --- | --- | --- |
| **1. Remote Granularity** | **A.** 3 domain-group remotes (`workforce`, `inventory`, `commerce`)<br/>**B.** 1 remote per bounded context (6 remotes: `identities`, `smiths`, `materials`, `commissions`, `treasury`, `procurement`) | **Option A** (3 remotes) for pragmatic container count & cohesive domain coupling; Option B if strict 1:1 service parity is preferred. |
| **2. Repo Topology** | **A.** Separate polyrepos (`rivendell-forge-mf-*`) mirroring backend repos<br/>**B.** Frontend monorepo inside `rivendell-forge-web` (`apps/shell`, `apps/mf-*`, `packages/shell-sdk`) with independent `Containerfile`s | **Preference (suggestion for now): Option A (independent polyrepos)** for full symmetry with backend repos and clean repo-level ownership — will pair with a lightweight Shell SDK distribution strategy (e.g., Host-exposed `forge_shell/*` modules + typed `.d.ts` contract in `rivendell-forge-docs/` or a small shared package). |
| **3. Shared Shell Contract Delivery** | **A.** Host-exposed federated modules (`forge_shell/*`) + checked-in `.d.ts` contract<br/>**B.** Shared internal package (`@rivendell/forge-shell-sdk`) | **Option A** pairs cleanly with independent polyrepos (zero npm registry overhead); Option B if a shared package repo/workspace is preferred. |
| **4. Edge Gateway Choice** | **A.** **Envoy** (native `jwt_authn` local Ed25519 JWKS, `x-request-id`, gRPC-Web, OTel, circuit breaking)<br/>**B.** Custom **`xcaddy`** (Go local JWKS/rate-limit plugins + concise `Caddyfile` + OTel/UUID)<br/>**C.** **Traefik** (YAML file provider + live dashboard + middlewares)<br/>**D.** Lightweight **Custom Go Gateway** (`httputil.ReverseProxy` + local JWKS) | Decide at Slice 12.0 alongside Decision #5 (`jwt_authn` makes **Envoy** or **`xcaddy`/Go** especially attractive for zero-hop local JWKS validation). |
| **5. Edge JWT AuthN Model** | **A.** **Defense-in-Depth** — gateway rejects invalid JWTs at `:8080` and forwards `Authorization: Bearer`; services keep local JWT verification & RBAC (works cleanly with internal gRPC `:9093`)<br/>**B.** **Full Edge Offload** — gateway strips `Authorization`, injects trusted `X-Auth-*` headers, seals backend host ports, and defines a separate internal gRPC auth mechanism | **Option A (Defense-in-Depth)** for zero header-spoofing risk and seamless internal gRPC compatibility (Section 3). |
| **6. Extra Slice 12 Refactors** | Keep Slice 12 focused on Edge Gateway + Microfrontends, or also attach a **post-Slice-11 backend refactoring & coverage pass** (Slices 7–11 services)? | Keep Edge Gateway (`12.1`) + Microfrontends (`12.2–12.5`) as the core track; decide on a backend refactoring pass (`12.6`) after Slice 11 wraps up. |

---

## 5. Proposed Incremental Execution Plan

### Slice 12.0 — Alignment & Architecture Decision Records
- [ ] Run `/grill-me` to lock Decisions #1–#6 above (including gateway choice, edge JWT AuthN model, zero-hop local JWKS vs. `forward_auth`, exact public-route bypass list, and standardized `401` JSON body format from Section 3).
- [ ] Author and accept a dedicated **Slice 12 ADR — Edge Gateway Evolution, First-Layer JWT AuthN & Microfrontends Architecture** (updating/superseding [ADR 0009](../docs/adr/0009-web-ui-and-gateway-baseline.md) and clarifying [ADR 0003](../docs/adr/0003-auth-and-workforce-boundary.md)).
- [ ] Author `specs/012-gateway-and-microfrontends.md` defining gateway routing, edge JWT filter & public-route bypass rules, Host/Remote contracts, failure-isolation acceptance criteria, and Compose setup.

### Slice 12.1 — Edge Gateway Upgrade & First-Layer JWT Filter
- [ ] Implement the chosen gateway upgrade in `infra/` and `infra/compose.yml` (isolated from MFE changes so gateway behavior is verified first).
- [ ] Configure the first-layer JWT AuthN filter on protected `/v1/*` routes (whitelisting `/health/*`, `/.well-known/jwks.json`, `/v1/auth/{register,login,refresh,logout}`, and static assets) and verify `401` edge rejection without hitting downstream services.
- [ ] Preserve single-origin `:8080` routing for all 6 backend services, `/health/*`, `rivendell-forge-portal`, `/*` → `web:80`, and `X-Request-Id` / W3C `traceparent` propagation; wire chosen middlewares (rate limiting, caching headers, metrics/dashboard).
- [ ] Verify existing SPA + Customer Portal + Android client + all backend E2E flows pass 100% green before starting MFE extraction.

### Slice 12.2 — App Shell & Shared SDK Extraction
- [ ] Extract clean Shell SDK boundary (`useAuth`, `useToast`, `createAuthenticatedClient` / single-flight refresh middleware, `ModalShell`, `DrawerShell`, `Badges`, Tailwind v4 Twilight Forge tokens).
- [ ] Configure `@module-federation/vite` in the Host (`rivendell-forge-web`) with strict React/Router/TanStack Query singletons.
- [ ] Add `<RemoteErrorBoundary>` and `<Suspense>` route wrappers + unit tests verifying graceful fallback on remote load failure.

### Slice 12.3 — Pilot Remote Migration (`mf-inventory` or `mf-materials`)
- [ ] Extract the first remote end-to-end (chosen because `materials` has clean OpenAPI boundaries, drawers/modals, and 99%+ unit test coverage from Slice 4.1).
- [ ] Wire gateway route `/mf/<pilot>/*` (`no-cache` header on `remoteEntry.js`, immutable on hashed assets) and add the remote container to `infra/compose.yml`.
- [ ] Verify: standalone `make typecheck lint coverage build build-image`, live Compose E2E on `http://localhost:8080`, single-flight `401` refresh from inside the remote, and graceful fallback when the pilot remote container is stopped (`podman stop`).

### Slice 12.4 — Migrate Remaining Domain Remotes
- [ ] Extract remaining domain feature sets (`workforce`, `commerce`, etc.) following the proven pilot blueprint.
- [ ] Retire migrated feature code from the Host so `rivendell-forge-web` remains a thin, fast App Shell.
- [ ] Verify cross-remote React Query invalidation (e.g., onboarding a smith in `identities` refreshes `smiths` roster) and shared RBAC route guards.

### Slice 12.5 — Hardening, Coverage & Optional Post-Slice-11 Sweep
- [ ] Confirm every Host & Remote passes `make typecheck`, `make lint`, `make coverage` (≥ 80%), and `make build-image`.
- [ ] Update `AGENTS.md`, `README.md`, `infra/README.md`, `specs/`, and `docs/retrospectives.md`; check off Slice 12 in `dev/roadmap.md` and remove `dev/slice-12-microfrontends-plan.md`.
- [ ] *(Optional — decide at Slice 12.0)* Run a second backend code-quality & coverage sweep across Slices 7–11 services (`commissions`, `treasury`, `procurement`).
