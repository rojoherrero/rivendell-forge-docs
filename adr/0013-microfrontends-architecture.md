# ADR 0013: Microfrontends Architecture for the Staff Console

- **Status:** Accepted *(Amended by [ADR 0016](0016-standardize-mfes-on-react-retire-wasm-crud.md) — WASM CRUD remotes retired; Staff Console standardized on React 19 / TypeScript)*
- **Date:** 2026-12-24
- **Amends:** [ADR 0009](0009-web-ui-and-gateway-baseline.md) (Web UI architecture section; single-origin gateway & containerized Node 22 toolchain remain in force)

## Context

In Slice 3 ([ADR 0009](0009-web-ui-and-gateway-baseline.md)), `rivendell-forge-web` was introduced as a modular React 19 + TypeScript + Vite + Tailwind v4 SPA behind the single-origin Caddy gateway (`:8080`). Today it hosts three existing domains (`identities`, `smiths`, `materials`), refactored in Slice 4.1 into clean `src/features/<domain>/` seams with 96.65% test coverage.

Upcoming slices add several new domain UIs to the Staff Console (`commissions` in Slice 8, `treasury` in Slice 10, `procurement` in Slice 13, `lorekeeper` in Slice 14). Evolving the Staff Console into a **Microfrontends (MFE)** architecture now — while only three domains exist — lets us extract existing features once and build every future domain UI natively as an independently deployable remote, matching our backend polyrepo philosophy ([ADR 0002](0002-polyrepo-and-contracts.md)).

## Decision

### 1. Composition Mechanism — Dual-Capable Host (Runtime ESM Module Federation + Framework-Agnostic WASM Mount)
- Use **`@module-federation/vite`** for native runtime ESM federation across Vite 6 + React 19 + TypeScript remotes.
- In addition, support **framework-agnostic WebAssembly (WASM) / imperative remotes** (targeting **Rust + WASM** via Leptos or Yew + `wasm-bindgen` starting in Slice 8+ remotes such as `mf-commerce`) via a standard native ESM lifecycle contract: `mount(container: HTMLElement, bridge: ForgeShellBridge): Promise<() => void> | (() => void)`.
- The Host (`rivendell-forge-web`) lazily loads both React remotes (`/mf/<remote>/remoteEntry.js`) and WASM remotes (`/mf/<remote>/entry.js` + `.wasm` assets) over relative paths behind the single-origin `:8080` gateway — zero CORS configuration and true independent container deployments (rebuilding/redeploying any remote requires zero rebuild of the Host).

### 2. Domain-Group Remote Granularity & Polyrepo Topology
- Organize Staff Console remotes by cohesive **domain group** in independent **SHA-256 polyrepos** mirroring backend services:
  - **`rivendell-forge-web` (Host / App Shell):** Authentication (`/login`, token lifecycle, single-flight refresh), Layout/Sidebar, backend `/health/*` readiness pills, top-level routing + `<RequireRole>` guards, `<RemoteErrorBoundary>` isolation, and exported Shell SDK modules (`forge_shell/*`). Retains only `identity.d.ts` (for `/v1/auth/*`) and drops `smiths.d.ts` and `materials.d.ts` completely.
  - **`rivendell-forge-mf-inventory`** (routed at `/mf/inventory/*`, federated name `mf_inventory`): Owns **Materials Vault** (`/materials`) in Slice 7 and future **Procurement** (Slice 13).
  - **`rivendell-forge-mf-workforce`** (routed at `/mf/workforce/*`, federated name `mf_workforce`): Owns **Forge Roster** (`/smiths`), **My Workbench** (`/me`), **Steward Identity Directory** (`/admin/identities`), and Smith-specific domain badges (`RankBadge`, `AvailabilityBadge`, `SpecialtyBadge`).
  - *(Future Slice 8+)* **`rivendell-forge-mf-commerce`** (`/mf/commerce/*`, `mf_commerce`): **Commissions** (Slice 8) + **Treasury** (Slice 10) — prime candidate to be built natively in **Rust + WebAssembly** (Leptos or Yew) mounting via `ForgeShellBridge`.
- Each remote exports **named page components** (e.g., `mf_inventory/MaterialsPage`, `mf_workforce/SmithsPage`, `mf_workforce/WorkbenchPage`, `mf_workforce/IdentitiesPage`) rather than prefix-scoped sub-routers, preserving all existing Staff Console URLs (`/smiths`, `/materials`, `/me`, `/admin/identities`) and keeping RBAC guards explicitly visible in Host `App.tsx`.

### 3. Shared Singletons & Host-Exposed Shell SDK (`forge_shell/*`)
- **Strict shared singletons:** `react`, `react-dom`, `react-router-dom`, and `@tanstack/react-query` (`singleton: true`). This guarantees a single React tree, shared navigation context, and shared TanStack Query cache so cross-domain invalidations (e.g., onboarding a smith in `IdentitiesPage` invalidating `["smiths"]`) continue working transparently.
- **Host-exposed Shell SDK modules (`forge_shell/*`):**
  - `forge_shell/auth` — `useAuth()` (`user`, `isLoading`, `login`, `logout`, `hasRole`, `isSteward`, `isWorker`, `canManageProfiles`).
  - `forge_shell/toast` — `useToast()` (`pushToast`).
  - `forge_shell/api` — `createAuthenticatedClient<Paths>()`, `getAuthMiddleware()`, `getApiOrigin()`, `extractApiError()`. Remotes **never** read `sessionStorage` or run independent refresh loops; every remote API client shares the Host's single-flight `401` refresh-token rotation lock while generating its own domain OpenAPI types (`openapi-typescript`).
  - `forge_shell/ui` — Cross-domain primitives only: `ModalShell`, `DrawerShell`, `RoleBadge`, `StatusBadge`, `ALL_ROLES`.
  - `forge_shell/bridge` — Imperative, **zero-React** bridge (`ForgeShellBridge`) passed into `<ImperativeRemoteMount>` for WebAssembly / non-React remotes: `authorizedFetch(input, init)` (reusing the Host's single-flight `401` refresh lock), `getApiOrigin()`, `getUser()`, `subscribeAuth(listener)`, `pushToast(tone, title, description?)`, `navigate(to, options?)`, and `invalidateQueries(queryKey)`.
- **Versioned contracts in `rivendell-forge-docs/contracts/mfe/`:**
  - `forge-shell-v1.d.ts` (TypeScript module declarations for `forge_shell/*`) and `twilight-forge-theme.css` (Dark Elven Twilight Forge Tailwind v4 `@theme` design tokens).
  - Following [ADR 0002](0002-polyrepo-and-contracts.md), each repo runs `make gen-contracts` (alongside `make gen-api`) to copy these contracts into committed `src/contracts/`, keeping every repo's `Containerfile` 100% self-contained with zero parent-directory build context or npm registry overhead.

### 4. Tailwind CSS v4 Strategy Across Host & Remotes
- **Host (`rivendell-forge-web`)** loads full Tailwind CSS v4 (`@import "tailwindcss";` + `@theme` tokens from `twilight-forge-theme.css` + `@layer base` styling).
- **Remotes (`rivendell-forge-mf-*`)** bundle their own Tailwind v4 utility classes using `@import "tailwindcss/theme" reference;`, `@import "../contracts/twilight-forge-theme.css";`, and `@import "tailwindcss/utilities";` — deliberately omitting `@import "tailwindcss/preflight";` from federated entrypoints so loading a remote never re-applies or clobbers Host base resets. Standalone remote dev entrypoints (`src/dev/standalone.css`) include Preflight so isolated preview matches the Host.

### 5. Gateway Routing, Caching & Failure Isolation
- **Gateway (`infra/caddy/Caddyfile`, carried forward into Slice 11) & Ultra-Lean Static Runtime (`static-web-server` v3):**
  - Package Host (`rivendell-forge-web`) and every MFE Remote (`rivendell-forge-mf-*`) as a ~4 MB rootless **Rust `joseluisq/static-web-server:3.0.0-beta.6`** scratch container listening on `:8080` (`USER 65532:65532`, `sws.toml`, built-in `/livez` & `/readyz`, gzip/brotli/zstd, `application/wasm` MIME) — keeping `caddy:2-alpine` strictly on the `:8080` edge gateway.
  - Route `/mf/inventory/*` → `mf-inventory:8080` and `/mf/workforce/*` → `mf-workforce:8080` (stripping `/mf/<name>` via `handle_path`), and `/*` → `web:8080`.
  - Serve `/remoteEntry.js` and WASM `/entry.js` with `Cache-Control: no-cache` so browsers pick up independent remote deploys immediately.
  - Serve content-hashed `/assets/**` and `/**/*.wasm` binaries with `Cache-Control: public, max-age=31536000, immutable` (ensuring `Content-Type: application/wasm` for `.wasm` streaming compilation via `WebAssembly.instantiateStreaming`).
  - Enable `page-fallback = "/public/index.html"` on the Host SPA only; disable SPA fallback on Remotes so missing chunks return `404`.
- **Failure Isolation:**
  - The Host wraps every lazy federated route in `<RemoteErrorBoundary>` + `<Suspense>` so a crashed or offline remote container renders a Twilight Forge degraded panel with a **Retry** action rather than white-screening the Staff Console.
  - The Host sidebar keeps probing backend services (`/health/identity`, `/health/smiths`, `/health/materials`) without polling remote containers.

### 6. Lean Standalone Remote Dev & Test Loop
- Every remote maintains ADR 0009 containerized Node 22 `Makefile` targets (`install`, `gen-api`, `gen-contracts`, `typecheck`, `lint`, `test`, `coverage`, `build`, `dev`, `build-image`) and ≥ 80% line coverage.
- Each remote ships a lightweight **standalone dev/test harness** mocking `forge_shell/*` (configurable dev persona, toast sink, authenticated client factory) with Vite proxying `/v1/*` to `http://localhost:8080` and Vitest mocking `globalThis.fetch`. Browser API mocking via MSW remains deferred in the Icebox.

## Consequences

- **Positive:** Future domain UIs (`commissions`, `treasury`, `procurement`, `lorekeeper`) are built natively as remotes with independent build/test/deploy lifecycles and small, cohesive repos.
- **Positive:** Host App Shell stays tiny and domain-agnostic (`identity.d.ts` only); stopping one remote container degrades only its routes while the rest of the Forge remains operational.
- **Trade-off:** Adds one lightweight static Caddy container (~15 MB RAM) per remote in `infra/compose.yml` and requires keeping `contracts/mfe/` in sync via `make gen-contracts` when Shell SDK APIs evolve.
- **Future alignment:** Slice 11 (Edge Gateway Evolution) preserves the `/mf/*` path & `Cache-Control` rules; Slice 9 (`rivendell-forge-portal`) remains a separate customer-facing app outside the Staff Console shell.
