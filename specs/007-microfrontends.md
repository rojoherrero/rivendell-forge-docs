# Slice 7 Spec — Microfrontends Evolution (`rivendell-forge-web`)

> [!NOTE]
> **Post-Slice 7 Amendments:**
> - **Slice 9 ([ADR 0014](../docs/adr/0014-edge-gateway-and-lean-bff.md), [Spec 009](009-edge-gateway-bff.md)):** Caddy (`:8080`) was replaced by Rust `rivendell-forge-gateway` with `HttpOnly` cookie BFF auth (`/bff/auth/*`, `/bff/health`) — browser `sessionStorage` token handling was removed from `rivendell-forge-web`.
> - **Slice 10:** `DrawerShell` was retired from `forge_shell/ui` and `contracts/mfe/` in favor of centered `ModalShell` (`size="detail"`) modals.
> - **[ADR 0016](../docs/adr/0016-standardize-mfes-on-react-retire-wasm-crud.md):** Go+WASM `rivendell-forge-mf-commerce` is **frozen** and scheduled for an in-place React 19/TS rewrite in **Slice 15**, which will retire `forge_shell/bridge` (`ForgeShellBridge` / `<ImperativeRemoteMount>`).

> **Status:** Implemented (2026-12-24) *(Decisions locked in [ADR 0013](../docs/adr/0013-microfrontends-architecture.md))*  
> **Depends on:** [ADR 0002](../docs/adr/0002-polyrepo-and-contracts.md), [ADR 0009](../docs/adr/0009-web-ui-and-gateway-baseline.md), [ADR 0013](../docs/adr/0013-microfrontends-architecture.md).

---

## 1. Goals

1. Evolve **`rivendell-forge-web`** from a monolithic Staff Console SPA into a thin **App Shell (Host)** powered by **`@module-federation/vite`** runtime ESM federation.
2. Extract the three existing domains into two independently deployable SHA-256 polyrepo remotes:
   - **`rivendell-forge-mf-inventory`** (`mf_inventory`, `/mf/inventory/*`): Materials Vault (`/materials`).
   - **`rivendell-forge-mf-workforce`** (`mf_workforce`, `/mf/workforce/*`): Forge Roster (`/smiths`), My Workbench (`/me`), and Steward Identity Directory (`/admin/identities`).
3. Expose a clean, versioned **Shell SDK** (`forge_shell/{auth,toast,api,ui}`) for React remotes **and** a framework-agnostic **`ForgeShellBridge` + `<ImperativeRemoteMount>`** (`mount(container, bridge) => unmount`) contract for **WebAssembly** remotes (targeting Rust + WASM via Leptos/Yew in Slice 8+ such as `mf-commerce`) so every remote — React or WASM — shares one single-flight `401` refresh-token rotation lock, one auth session, one toast channel, one router, and one TanStack Query cache with zero duplicated `sessionStorage` access.
4. Preserve all existing Staff Console routes, Dark Elven Twilight Forge styling, RBAC guards, and containerized Node 22 developer workflows while adding graceful `<RemoteErrorBoundary>` isolation when a remote container is down.

## 2. Non-Goals

- Edge Gateway replacement or first-layer JWT authentication (deferred to **Slice 9**).
- Customer-facing Patron Portal (`rivendell-forge-portal`, **Slice 16**).
- Commissions domain UI (`mf-commerce`, **Slice 8**).
- Browser MSW API mocking (kept in Icebox; remotes use a lean Shell SDK dev harness + `:8080` Vite proxy + Vitest fetch mocks).

---

## 3. Topology & Gateway Routing

```mermaid
flowchart TB
    Browser["Browser (http://localhost:8080)"] --> GW["Caddy Gateway (:8080)"]

    GW -->|"/* (App Shell SPA)"| Host["web — rivendell-forge-web (:80)<br/>Host + forge_shell/* SDK"]
    GW -->|"/mf/inventory/*"| Inv["mf-inventory — rivendell-forge-mf-inventory (:80)<br/>MaterialsPage"]
    GW -->|"/mf/workforce/*"| Wf["mf-workforce — rivendell-forge-mf-workforce (:80)<br/>SmithsPage, WorkbenchPage, IdentitiesPage"]
    GW -->|"/v1/* & /health/*"| API["Backend Services<br/>(identity :8081, smiths :8082, materials :8083)"]

    Host -. "Runtime ESM /mf/inventory/remoteEntry.js" .-> Inv
    Host -. "Runtime ESM /mf/workforce/remoteEntry.js" .-> Wf
```

### 3.1 Static Runtime (`static-web-server` v3) & Caddy Gateway Rules (`infra/caddy/Caddyfile`)

- Host (`web`) and all Remotes (`mf-inventory`, `mf-workforce`) run rootless **Rust `joseluisq/static-web-server:3.0.0-beta.6`** scratch containers (~4 MB, `USER 65532:65532`, `:8080`, `sws.toml`, built-in `/livez` & `/readyz`).
- Gateway routes:
  - `handle_path /mf/inventory/*` → `reverse_proxy mf-inventory:8080`
  - `handle_path /mf/workforce/*` → `reverse_proxy mf-workforce:8080`
  - `handle` (default) → `reverse_proxy web:8080`
- Caching headers configured in `sws.toml` (`cache-control-headers = false` + explicit `[[advanced.headers]]`):
  - `/remoteEntry.js` and WASM `/entry.js` (plus Host `/index.html`): `Cache-Control: no-cache`
  - `/assets/**` and `/**/*.wasm`: `Cache-Control: public, max-age=31536000, immutable` (`Content-Type: application/wasm` for streaming instantiation)
- Remote `sws.toml` omits `page-fallback` so missing `.js`/`.css`/`.wasm` chunks return `404` and trigger `<RemoteErrorBoundary>` cleanly; Host `sws.toml` enables `page-fallback = "/public/index.html"` for SPA client routing.

---

## 4. Module Federation Contracts

### 4.1 Shared Singletons (Host & All Remotes)

| Package | Singleton | Notes |
| --- | --- | --- |
| `react` | `true` | Single React 19 tree & hooks dispatcher |
| `react-dom` | `true` | Single DOM renderer |
| `react-router-dom` | `true` | Shared `<BrowserRouter>` context (`Link`, `useLocation`, `Navigate`) |
| `@tanstack/react-query` | `true` | Shared `QueryClient` cache for cross-domain invalidations (`["smiths"]`, `["my-smith"]`, etc.) |

*(Tree-shaken stateless libraries like `lucide-react` and `openapi-fetch` are NOT forced as singletons so remotes only bundle the icons/helpers they use.)*

### 4.2 Host Exposed Modules (`name: "forge_shell"`)

Canonical TypeScript declarations live in [`contracts/mfe/forge-shell-v1.d.ts`](../contracts/mfe/forge-shell-v1.d.ts) and are synced into each remote's committed `src/contracts/forge-shell-v1.d.ts` via `make gen-contracts`.

| Module | Exports |
| --- | --- |
| `forge_shell/auth` | `useAuth`, types `Role`, `IdentityStatus`, `AuthUser`, `AuthContextValue` |
| `forge_shell/toast` | `useToast`, types `ToastTone`, `ToastContextValue` |
| `forge_shell/api` | `createAuthenticatedClient`, `getAuthMiddleware`, `getApiOrigin`, `extractApiError`, type `ApiErrorInfo` |
| `forge_shell/ui` | `ModalShell`, `DrawerShell`, `RoleBadge`, `StatusBadge`, `ALL_ROLES`, types `ModalShellProps`, `DrawerShellProps` |
| `forge_shell/bridge` | Imperative zero-React `ForgeShellBridge` (`authorizedFetch`, `getApiOrigin`, `getUser`, `subscribeAuth`, `pushToast`, `navigate`, `invalidateQueries`) and `ForgeImperativeRemote` (`mount(container, bridge) => unmount`) for WebAssembly / non-React remotes |

### 4.2.1 Imperative / WebAssembly Mount Contract (`<ImperativeRemoteMount>`)

Any WebAssembly remote (e.g., Rust + Leptos/Yew compiled via `wasm-bindgen` in Slice 8+) exposes a standard ES module with:

```ts
export function mount(
  container: HTMLElement,
  bridge: ForgeShellBridge,
): (() => void) | Promise<() => void>;
```

- The Host's `<ImperativeRemoteMount>` component renders an isolated DOM mount container, invokes `load()` (e.g., `import(/* @vite-ignore */ "/mf/commerce/entry.js")`), calls `mount(container, bridge)`, cleans up via the returned `unmount()` function on route exit, and forwards any async load/mount failure to `<RemoteErrorBoundary>`.
- `bridge.authorizedFetch(input, init)` routes requests through the Host's exact same Bearer token + single-flight `401` refresh pipeline, so Rust/WASM (`web_sys::fetch` / `wasm-bindgen` JS import) never touches tokens or `sessionStorage`.
- `twilight-forge-theme.css` CSS custom properties (`--color-forge-*`, `--color-mithril-*`, `--color-ember-*`, `--color-lorien-*`, `--color-crimson-*`, `--font-*`) are defined on `:root` by the Host, so WASM remotes can style natively with Tailwind v4 utilities or plain CSS variables without React or JS theme coupling.

### 4.3 Remote Exposed Modules

| Repo / Container | Federation Name | Entry Path | Exposed Modules | Host Routes |
| --- | --- | --- | --- | --- |
| `rivendell-forge-mf-inventory` (`mf-inventory`) | `mf_inventory` | `/mf/inventory/remoteEntry.js` | `./MaterialsPage` | `/materials` |
| `rivendell-forge-mf-workforce` (`mf-workforce`) | `mf_workforce` | `/mf/workforce/remoteEntry.js` | `./SmithsPage`, `./WorkbenchPage`, `./IdentitiesPage` | `/smiths`, `/me`, `/admin/identities` (`steward`) |

### 4.4 Tailwind CSS v4 & Theme Contract

- Canonical theme tokens live in [`contracts/mfe/twilight-forge-theme.css`](../contracts/mfe/twilight-forge-theme.css) and are synced into `src/contracts/twilight-forge-theme.css` via `make gen-contracts`.
- **Host (`src/index.css`):** imports `@import "tailwindcss";`, `@import "./contracts/twilight-forge-theme.css";`, and `@layer base` body/heading typography.
- **Remotes (`src/styles/remote.css`, imported by exposed pages):**
  ```css
  @import "tailwindcss/theme" reference;
  @import "../contracts/twilight-forge-theme.css";
  @import "tailwindcss/utilities";
  ```
  This emits every utility class used by the remote without re-emitting Preflight resets.
- **Remote Standalone Dev (`src/dev/standalone.css`):** imports full `@import "tailwindcss";` + `@import "../contracts/twilight-forge-theme.css";` + base background so `make dev` looks identical to the Host.

---

## 5. Failure Isolation & UX Contract

- Every remote route in `rivendell-forge-web` (`src/App.tsx`) is wrapped in `<RemoteErrorBoundary remoteName="...">` and `<Suspense fallback={<RemoteLoadingFallback />}>`.
- If a remote container is stopped (`podman stop`) or fails to load its chunk/entry, `<RemoteErrorBoundary>` catches the error and renders a Twilight Forge alert card with:
  - Remote display name (e.g., *"Materials Vault"*, *"Forge Roster"*)
  - Clear degraded message (*"This module is temporarily unavailable."*)
  - A **Retry** button that resets the error boundary and re-mounts the lazy remote (with cache-busting recovery or fresh lazy mount).
- Navigating to any other route (e.g., `/smiths` while `mf-inventory` is down, or `/materials` while `mf-workforce` is down) works with zero impact.

---

## 6. Quality Gates & Acceptance Criteria

1. **Self-Contained Polyrepos:** `rivendell-forge-web`, `rivendell-forge-mf-inventory`, and `rivendell-forge-mf-workforce` each build cleanly via `make build-image` with zero parent-directory build context (`../`).
2. **Code Quality & Coverage:** All three repos pass `make typecheck`, `make lint`, `make test`, and `make coverage` with **≥ 80% line coverage** and all non-test source files **≤ 350 LOC**.
3. **Host Domain Cleanliness:** `rivendell-forge-web` removes `src/api/gen/{smiths,materials}.d.ts`, `src/features/*`, domain page files (`SmithsPage`, `MaterialsPage`, `IdentitiesPage`, `WorkbenchPage`), and Smith badges (`RankBadge`, `AvailabilityBadge`, `SpecialtyBadge`).
4. **Live Runtime Federation E2E (`http://localhost:8080`):**
   - `GET /mf/inventory/remoteEntry.js` and `GET /mf/workforce/remoteEntry.js` return `200 OK` with `Cache-Control: no-cache`.
   - Hashed `/mf/<remote>/assets/*.js` and `*.css` return `200 OK` with `Cache-Control: public, max-age=31536000, immutable`.
   - Login, `/smiths`, `/materials`, `/me`, and `/admin/identities` load and function end-to-end against real `identity`, `smiths`, and `materials` backends.
   - Single-flight `401` refresh works seamlessly when triggered from inside federated remotes.
   - Cross-domain TanStack Query cache invalidation (`IdentitiesPage` → `["smiths"]`) works seamlessly via the shared `QueryClient`.
   - Stopping `mf-inventory` (`podman stop`) degrades `/materials` into `<RemoteErrorBoundary>` while `/smiths`, `/me`, and `/admin/identities` remain 100% healthy; restarting `mf-inventory` restores `/materials` without rebuilding or restarting `web` (Host).
