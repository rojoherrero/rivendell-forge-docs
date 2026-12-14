# Slice 8 — Refactoring Round 2 & Microfrontends Evolution

> **Status:** Planned (Draft — decisions to be locked via `/grill-me` + ADR before execution)  
> **Trigger:** Executed after Slices 5–7 (`commissions`, `treasury`, `procurement`) land, when `rivendell-forge-web` spans 6 bounded contexts and merits a second architectural refactoring pass.  
> **Initial Scope:** (1) Swap the edge gateway from **Caddy → Traefik** (keeping `caddy:2-alpine` inside static SPA/remote containers), and (2) evolve `rivendell-forge-web` from a modular SPA into a **Microfrontends (MFE)** architecture — with room to attach a post-Slice-7 backend refactoring/coverage pass if needed.

---

## 1. Why Slice 8 Is the Right Time

- **Right scale:** After Slices 5–7, the frontend covers 6 distinct bounded contexts (`identity`, `smiths`, `materials`, `commissions`, `treasury`, `procurement`). Splitting earlier would be premature overhead; splitting here solves real bundle, ownership, and independent-release boundaries.
- **Prepared seams:** Slice 4.1 already refactored `rivendell-forge-web` into self-contained `src/features/<domain>/` modules with thin `src/pages/` orchestrators and shared `src/components/{ModalShell,DrawerShell,Badges}` primitives — giving us clean migration seams instead of a rewrite.
- **Backend parity:** Mirrors the polyrepo microservice philosophy ([ADR 0002](../docs/adr/0002-polyrepo-and-contracts.md)): each domain UI can build, test (`make coverage`), version, and deploy its own slim OCI container independently while preserving a cohesive **Dark Elven Twilight Forge** UX.

---

## 2. Target Architecture (Runtime Module Federation)

```mermaid
flowchart TB
    Browser["Browser (http://localhost:8080)"] --> GW["Traefik Edge Gateway (:8080)<br/>(YAML file provider, middlewares, dashboard)"]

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
4. **Traefik Edge Gateway & Caching Rules:**
   - Replace the edge Caddy container (`infra/caddy/`) with **Traefik** (`infra/traefik/`) using its **hot-reloading YAML file provider** (no `podman.socket` required for rootless Podman) plus local-only dashboard and reusable middlewares (`X-Request-Id` propagation, rate-limiting/headers, optional OTel metrics).
   - Keep `caddy:2-alpine` inside static Host & Remote containers purely as a lightweight static file server.
   - Serve `/mf/<remote>/remoteEntry.js` with `Cache-Control: no-cache` (immediate pickup of new remote deploys) and `/mf/<remote>/assets/*` (content-hashed JS/CSS) with `Cache-Control: public, max-age=31536000, immutable`.
5. **Containerized Dev & Testing Parity (ADR 0009):**
   - Every remote keeps containerized Node 22 `Makefile` targets (`make install`, `make gen-api`, `make typecheck`, `make lint`, `make coverage`, `make build`, `make dev`, `make build-image`).
   - Each remote includes a lightweight **standalone dev/test harness** mocking the Shell SDK (`Auth`, `Toast`, `QueryClient`) so developers and AI agents can develop and unit-test a remote in isolation without spinning up the full stack.

---

## 3. Open Design Decisions (To Lock via `/grill-me` + ADR 0011)

Before starting implementation, align on four choices:

| Decision | Options | Initial Leaning |
| --- | --- | --- |
| **1. Remote Granularity** | **A.** 3 domain-group remotes (`workforce`, `inventory`, `commerce`)<br/>**B.** 1 remote per bounded context (6 remotes: `identities`, `smiths`, `materials`, `commissions`, `treasury`, `procurement`) | **Option A** (3 remotes) for pragmatic container count & cohesive domain coupling; Option B if strict 1:1 service parity is preferred. |
| **2. Repo Topology** | **A.** Separate polyrepos (`rivendell-forge-mf-*`) mirroring backend repos<br/>**B.** Frontend monorepo inside `rivendell-forge-web` (`apps/shell`, `apps/mf-*`, `packages/shell-sdk`) with independent `Containerfile`s | **Preference (suggestion for now): Option A (independent polyrepos)** for full symmetry with backend repos and clean repo-level ownership — will pair with a lightweight Shell SDK distribution strategy (e.g., Host-exposed `forge_shell/*` modules + typed `.d.ts` contract in `rivendell-forge-docs/` or a small shared package). |
| **3. Shared Shell Contract Delivery** | **A.** Host-exposed federated modules (`forge_shell/*`) + checked-in `.d.ts` contract<br/>**B.** Shared internal package (`@rivendell/forge-shell-sdk`) | **Option A** pairs cleanly with independent polyrepos (zero npm registry overhead); Option B if a shared package repo/workspace is preferred. |
| **4. Extra Slice 8 Refactors** | Keep Slice 8 focused on Traefik + Microfrontends, or also attach a **post-Slice-7 backend refactoring & coverage pass** (Slices 5–7 services)? | Keep Traefik (`8.1`) + Microfrontends (`8.2–8.5`) as the core track; decide on a backend refactoring pass (`8.6`) after Slice 7 wraps up. |

---

## 4. Proposed Incremental Execution Plan

### Slice 8.0 — Alignment & Architecture Decision Records
- [ ] Run `/grill-me` to lock Decisions #1–#4 above.
- [ ] Author and accept **ADR 0011 — Traefik Edge Gateway & Microfrontends Architecture** (superseding [ADR 0009](../docs/adr/0009-web-ui-and-gateway-baseline.md)).
- [ ] Author `specs/008-gateway-and-microfrontends.md` defining Traefik routing/middlewares, Host/Remote contracts, failure-isolation acceptance criteria, and Compose setup.

### Slice 8.1 — Edge Gateway Swap (Caddy → Traefik)
- [ ] Replace `infra/caddy/` with `infra/traefik/` (static config + hot-reloaded dynamic YAML file provider, zero `podman.socket` dependency) in `infra/compose.yml`.
- [ ] Preserve single-origin `:8080` routing for all 6 backend services, `/health/*`, `/*` → `web:80`, and `X-Request-Id` header propagation; expose Traefik dashboard locally.
- [ ] Verify existing SPA + all backend E2E flows pass 100% green before starting MFE extraction (isolates gateway changes from Module Federation changes).

### Slice 8.2 — App Shell & Shared SDK Extraction
- [ ] Extract clean Shell SDK boundary (`useAuth`, `useToast`, `createAuthenticatedClient` / single-flight refresh middleware, `ModalShell`, `DrawerShell`, `Badges`, Tailwind v4 Twilight Forge tokens).
- [ ] Configure `@module-federation/vite` in the Host (`rivendell-forge-web`) with strict React/Router/TanStack Query singletons.
- [ ] Add `<RemoteErrorBoundary>` and `<Suspense>` route wrappers + unit tests verifying graceful fallback on remote load failure.

### Slice 8.3 — Pilot Remote Migration (`mf-inventory` or `mf-materials`)
- [ ] Extract the first remote end-to-end (chosen because `materials` has clean OpenAPI boundaries, drawers/modals, and 99%+ unit test coverage from Slice 4.1).
- [ ] Wire Traefik route `/mf/<pilot>/*` (`no-cache` middleware on `remoteEntry.js`, immutable on hashed assets) and add the remote container to `infra/compose.yml`.
- [ ] Verify: standalone `make typecheck lint coverage build build-image`, live Compose E2E on `http://localhost:8080`, single-flight `401` refresh from inside the remote, and graceful fallback when the pilot remote container is stopped (`podman stop`).

### Slice 8.4 — Migrate Remaining Domain Remotes
- [ ] Extract remaining domain feature sets (`workforce`, `commerce`, etc.) following the proven pilot blueprint.
- [ ] Retire migrated feature code from the Host so `rivendell-forge-web` remains a thin, fast App Shell.
- [ ] Verify cross-remote React Query invalidation (e.g., onboarding a smith in `identities` refreshes `smiths` roster) and shared RBAC route guards.

### Slice 8.5 — Hardening, Coverage & Optional Post-Slice-7 Sweep
- [ ] Confirm every Host & Remote passes `make typecheck`, `make lint`, `make coverage` (≥ 80%), and `make build-image`.
- [ ] Update `AGENTS.md`, `README.md`, `infra/README.md`, and `dev/progress-log.md` + `dev/retrospectives.md`.
- [ ] *(Optional — decide at Slice 8.0)* Run a second backend code-quality & coverage sweep across Slices 5–7 services (`commissions`, `treasury`, `procurement`).
