# Slice 7 — Microfrontends Evolution (`rivendell-forge-web`)

> **Status:** Planned *(Next Slice — decisions to be locked via `/grill-me` + ADR before execution)*  
> **Trigger:** Executed immediately after Slice 6 (Observability) and *before* building Slices 8–13 (`commissions`, `rivendell-forge-portal`, `treasury`, Edge Gateway Evolution, `rivendell-forge-android`, `procurement`), so we only extract the 3 existing Staff Console domains once (`identity`, `smiths`, `materials`) and build every new domain UI from Slice 8 onward natively as a Microfrontend remote without redoing monolithic SPA screens.  
> **Initial Scope:** Evolve `rivendell-forge-web` from a modular SPA into a **Microfrontends (MFE)** architecture — thin App Shell (Host) + independently deployable domain Remotes routed behind `/mf/<remote>/*` on the existing Caddy `:8080` gateway — leaving the full Edge Gateway evolution & first-layer JWT AuthN cleanly deferred to **Slice 11**.

---

## 1. Why Slice 7 Is the Right Time

- **Avoid redoing future frontends:** Today the Staff Console only contains 3 domains (`identity`, `smiths`, `materials`). Converting to MFEs now avoids building `commissions` (Slice 8), `treasury` (Slice 10), `procurement` (Slice 13), and `lorekeeper` (Slice 14) inside a monolithic SPA only to extract them later.
- **Prepared seams:** Slice 4.1 already refactored `rivendell-forge-web` into self-contained `src/features/<domain>/` modules with thin `src/pages/` orchestrators and shared `src/components/{ModalShell,DrawerShell,Badges}` primitives — giving us clean migration seams instead of a rewrite.
- **Zero gateway blocker:** The existing single-origin Caddy gateway (`infra/caddy/Caddyfile`, `:8080`) supports `/mf/<remote>/*` path routing and `Cache-Control` headers in a few lines, so MFE adoption does not need to wait for the Slice 11 Edge Gateway upgrade.
- **Backend parity:** Mirrors the polyrepo microservice philosophy ([ADR 0002](../docs/adr/0002-polyrepo-and-contracts.md)): each domain UI builds, tests (`make coverage`), versions, and deploys its own slim OCI container independently while preserving a cohesive **Dark Elven Twilight Forge** UX.

---

## 2. Target Architecture (Runtime Module Federation)

```mermaid
flowchart TB
    Browser["Browser (http://localhost:8080)"] --> GW["Caddy Gateway (:8080)<br/>(Upgraded in Slice 11)"]

    GW -->|"/* (SPA shell)"| Host["App Shell / Host (:80)<br/>Router, Auth, Toast, QueryClient, Sidebar"]
    GW -->|"/mf/workforce/*"| MF1["Remote: Workforce<br/>(Identities + Smiths — Slice 7)"]
    GW -->|"/mf/inventory/*"| MF2["Remote: Inventory<br/>(Materials — Slice 7; + Procurement — Slice 13)"]
    GW -->|"/mf/commerce/* (Slice 8+)"| MF3["Future Remote: Commerce<br/>(Commissions — Slice 8; + Treasury — Slice 10)"]
    GW -->|"/v1/* & /health/*"| Backends["Backend Microservices<br/>(Go / Rust / Swift)"]

    Host -. "Runtime ESM remoteEntry.js<br/>+ shared singletons" .-> MF1
    Host -. "Runtime ESM remoteEntry.js<br/>+ shared singletons" .-> MF2
    Host -. "Future remote plug-in" .-> MF3
```

### Core Technical Pillars

1. **Composition Mechanism — `@module-federation/vite` (Runtime ESM Federation):**
   - Native fit for our Vite + React 19 + TypeScript stack.
   - Remotes are loaded lazily at runtime via `/mf/<remote>/remoteEntry.js` behind the single-origin Caddy gateway (`:8080`) — zero CORS hacks and true independent container deploys (rebuilding a remote requires zero rebuild of the Host).
2. **Host (App Shell) Responsibilities:**
   - Top-level routing (`/login`, `/me`, lazy-mounted remote routes), navigation sidebar, and live service/remote health pills.
   - Owns the **single** `AuthProvider`, **single** `ToastProvider`, **single** `QueryClientProvider`, and the **single-flight `401` refresh-token rotation middleware**.
   - Wraps every mounted remote in `<RemoteErrorBoundary>` + `<Suspense>` so a crashed or offline remote container renders a graceful degraded panel (*"Materials Vault temporarily unavailable — Retry"*) instead of white-screening the Forge.
3. **Shared Singletons & Shell Contract:**
   - **Shared singletons:** `react`, `react-dom`, `react-router-dom`, `@tanstack/react-query` — guarantees one React tree, shared navigation context, and shared query cache (so cross-domain cache invalidations like `identities` → `["smiths"]` continue to work transparently).
   - **Auth & API rule:** Remotes **never** read `sessionStorage` or run independent refresh loops. They consume the Host's shared auth middleware/client factory (e.g., exposed via `forge_shell/api-auth`) while generating their own domain OpenAPI types (`openapi-typescript`) from `rivendell-forge-docs/openapi/`.
   - **Shared UI & Theme Contract:** Dark Elven Twilight Forge Tailwind v4 design tokens (`forge-*`, `mithril-*`, `ember-*`, `lorien-*`, `crimson-*`) and primitives (`ModalShell`, `DrawerShell`, `Badges`) are shared so visual identity stays uniform across all remotes without CSS reset collisions.
4. **Caddy `/mf/*` Routing & Caching Rules (Carried Forward into Slice 11 Gateway):**
   - Wire `/mf/<remote>/*` routes in `infra/caddy/Caddyfile` (`:8080`).
   - Serve `/mf/<remote>/remoteEntry.js` with `Cache-Control: no-cache` (immediate pickup of new remote deploys) and `/mf/<remote>/assets/*` (content-hashed JS/CSS) with `Cache-Control: public, max-age=31536000, immutable`.
   - Keep `caddy:2-alpine` inside static Host & Remote containers purely for static file serving.
5. **Containerized Dev & Testing Parity (ADR 0009):**
   - Every remote keeps containerized Node 22 `Makefile` targets (`make install`, `make gen-api`, `make typecheck`, `make lint`, `make coverage`, `make build`, `make dev`, `make build-image`).
   - Each remote includes a lightweight **standalone dev/test harness** mocking the Shell SDK (`Auth`, `Toast`, `QueryClient`) — optionally paired with **MSW** (`VITE_MOCK_API=true`, see [dev/local-mocking-options.md](local-mocking-options.md)) — so developers and AI agents can develop and unit-test a remote in isolation without spinning up the full stack.

---

## 3. Open Design Decisions (To Lock via `/grill-me` + Slice 7 ADR)

Before starting implementation, align on three choices:

| Decision | Options | Initial Leaning |
| --- | --- | --- |
| **1. Remote Granularity** | **A.** Domain-group remotes (start with `workforce` [`identities` + `smiths`] and `inventory` [`materials`, later `procurement`]; add `commerce` in Slice 8 for `commissions`, later `treasury`)<br/>**B.** 1 remote per bounded context (start with `mf-identities`, `mf-smiths`, `mf-materials`; add `mf-commissions` in Slice 8, etc.) | **Option A** for pragmatic container count & cohesive domain coupling; Option B if strict 1:1 service parity is preferred. |
| **2. Repo Topology** | **A.** Separate polyrepos (`rivendell-forge-mf-*`) mirroring backend repos<br/>**B.** Frontend monorepo inside `rivendell-forge-web` (`apps/shell`, `apps/mf-*`, `packages/shell-sdk`) with independent `Containerfile`s | **Preference (suggestion for now): Option A (independent polyrepos)** for full symmetry with backend repos and clean repo-level ownership — will pair with a lightweight Shell SDK distribution strategy (e.g., Host-exposed `forge_shell/*` modules + typed `.d.ts` contract in `rivendell-forge-docs/` or a small shared package). |
| **3. Shared Shell Contract Delivery** | **A.** Host-exposed federated modules (`forge_shell/*`) + checked-in `.d.ts` contract<br/>**B.** Shared internal package (`@rivendell/forge-shell-sdk`) | **Option A** pairs cleanly with independent polyrepos (zero npm registry overhead); Option B if a shared package repo/workspace is preferred. |

---

## 4. Proposed Incremental Execution Plan

### Slice 7.0 — Alignment, ADR & Spec
- [ ] Run `/grill-me` to lock Decisions #1–#3 above (remote granularity, polyrepo vs. frontend monorepo, Shell SDK contract delivery).
- [ ] Author and accept a dedicated **Slice 7 ADR — Microfrontends Architecture** (updating/superseding the web UI architecture section of [ADR 0009](../docs/adr/0009-web-ui-and-gateway-baseline.md)).
- [ ] Author `specs/007-microfrontends.md` defining `/mf/*` gateway routing & caching headers, Host/Remote contracts, shared singleton rules, failure-isolation acceptance criteria, and Compose setup.

### Slice 7.1 — App Shell & Shared SDK Extraction
- [ ] Extract clean Shell SDK boundary (`useAuth`, `useToast`, `createAuthenticatedClient` / single-flight refresh middleware, `ModalShell`, `DrawerShell`, `Badges`, Tailwind v4 Twilight Forge tokens).
- [ ] Configure `@module-federation/vite` in the Host (`rivendell-forge-web`) with strict React/Router/TanStack Query singletons.
- [ ] Add `<RemoteErrorBoundary>` and `<Suspense>` route wrappers + unit tests verifying graceful fallback on remote load failure.

### Slice 7.2 — Pilot Remote Migration (`mf-inventory` or `mf-materials`)
- [ ] Extract the first remote end-to-end (`materials` — chosen because it has clean OpenAPI boundaries, drawers/modals, and 99%+ unit test coverage from Slice 4.1).
- [ ] Wire Caddy gateway route `/mf/<pilot>/*` (`no-cache` header on `remoteEntry.js`, `immutable` on hashed assets) in `infra/caddy/Caddyfile` and add the remote container to `infra/compose.yml`.
- [ ] Verify: standalone `make typecheck lint coverage build build-image`, live Compose E2E on `http://localhost:8080`, single-flight `401` refresh from inside the remote, and graceful fallback when the pilot remote container is stopped (`podman stop`).

### Slice 7.3 — Migrate Remaining Existing Domains (`identities` & `smiths`)
- [ ] Extract `identities` and `smiths` (into `mf-workforce` or individual remotes per Decision #1) following the proven pilot blueprint and wire their `/mf/<remote>/*` routes in Caddy + Compose.
- [ ] Retire migrated feature code from the Host so `rivendell-forge-web` remains a thin, fast App Shell ready to plug in Slice 8 (`commissions`) as a new remote from day one.
- [ ] Verify cross-remote React Query invalidation (e.g., onboarding a smith in `identities` refreshes `smiths` roster) and shared RBAC route guards.

### Slice 7.4 — Hardening, Coverage & Closeout
- [ ] Confirm Host & every Remote pass `make typecheck`, `make lint`, `make coverage` (≥ 80%), and `make build-image`.
- [ ] Update `AGENTS.md`, `README.md`, `infra/README.md`, `specs/`, and `docs/retrospectives.md`; check off Slice 7 in `dev/roadmap.md`, update `dev/slice-8-commissions-plan.md` / UI blueprint if needed, and remove `dev/slice-7-microfrontends-plan.md`.
