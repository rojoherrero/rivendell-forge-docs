# Slice 3 Spec — Single-Origin Gateway & Forge Web UI (`rivendell-forge-web`)

> [!NOTE]
> **Historical Baseline (Superseded):** The monolithic SPA and Caddy reverse proxy documented here were superseded by [Spec 007](007-microfrontends.md) / [ADR 0013](../docs/adr/0013-microfrontends-architecture.md) (Microfrontends Staff Console on `static-web-server` v3) and [Spec 009](009-edge-gateway-bff.md) / [ADR 0014](../docs/adr/0014-edge-gateway-and-lean-bff.md) (Rust Edge Gateway `rivendell-forge-gateway` + `HttpOnly` cookie BFF + `/bff/health`), with Slice 10 UI updates retiring drawers in favor of centered `ModalShell` detail modals and moving service health into a top-right popover. The historical Slice 3 spec is preserved below.

> **Status:** Implemented *(Slice 3 Parts 1 & 2)*  
> **Depends on:** [ADR 0009](../docs/adr/0009-web-ui-and-gateway-baseline.md), [Spec 001](001-identity-service.md), [Spec 002](002-smiths-service.md), [Spec 004](004-materials-service.md), [openapi/identity-v1.yaml](../openapi/identity-v1.yaml), [openapi/smiths-v1.yaml](../openapi/smiths-v1.yaml), [openapi/materials-v1.yaml](../openapi/materials-v1.yaml).

## 1. Goals

1. Expose the entire local Forge stack through a single-origin **Caddy Gateway** on `http://localhost:8080` with `X-Request-Id` propagation and zero CORS configuration.
2. Add a steward-only paginated **`GET /v1/identities`** endpoint to `rivendell-forge-identity` so stewards can browse and manage all accounts (including `steward` and `patron` users not present in `smiths`).
3. Build **`rivendell-forge-web`** (React + TypeScript + Vite + Tailwind v4 + TanStack Query + `openapi-typescript`/`openapi-fetch`) providing a complete role-aware UI for `identity`, `smiths`, and `materials` in a Dark Elven Twilight Forge aesthetic.

## 2. Non-Goals

- Custom BFF cookie translation, edge JWT verification, or rate limiting (kept out of the baseline Caddy proxy; revisited in the future Edge Gateway evolution).
- Commissions, Treasury, Procurement, Workshop, or Lorekeeper screens (future slices).
- Playwright browser E2E suite (Vitest + React Testing Library + live Compose smoke check suffice).

## 3. Backend Prerequisite — `GET /v1/identities` (`rivendell-forge-identity`)

- **AuthZ:** Requires authenticated caller with `steward` role (`401` unauthenticated, `403` non-steward).
- **Query parameters:**
  - `status` (optional): `active` | `deactivated` (`400` if invalid)
  - `role` (optional): `steward` | `master_smith` | `smith` | `patron` (`400` if invalid)
  - `limit` (optional): integer `1..100`, default `50` (`400` if out of range / non-integer)
  - `offset` (optional): integer `>= 0`, default `0` (`400` if negative / non-integer)
- **Response (`200 OK`):** `{ "items": [Identity, ...], "total": <int> }`, ordered deterministically by `created_at ASC, id ASC`.

## 4. Gateway Routing (`infra/caddy/Caddyfile`, `:8080`)

| Path | Upstream | Notes |
| --- | --- | --- |
| `/v1/auth/*`, `/v1/identities`, `/v1/identities/*`, `/.well-known/jwks.json` | `identity:8081` | Preserves or generates `X-Request-Id` |
| `/v1/smiths`, `/v1/smiths/*` | `smiths:8082` | Preserves or generates `X-Request-Id` |
| `/v1/materials`, `/v1/materials/*` | `materials:8083` | Preserves or generates `X-Request-Id` |
| `/health/identity` | `identity:8081/readyz` | Readiness probe for UI status pill |
| `/health/smiths` | `smiths:8082/readyz` | Readiness probe for UI status pill |
| `/health/materials` | `materials:8083/readyz` | Readiness probe for UI status pill |
| `/*` | `web:80` | Static SPA served by `rivendell-forge-web` |

## 5. Web UI Screens & Capabilities

1. **Sign In (`/login`):**
   - Email + password form (`POST /v1/auth/login`), clear inline validation/auth errors (`401` invalid credentials or deactivated account).
   - Stores short-lived Access JWT in memory and Refresh Token in `sessionStorage` for local dev reload continuity; executes single-flight `POST /v1/auth/refresh` on `401` and revokes on `POST /v1/auth/logout`.
2. **Forge Roster (`/smiths` & Smith detail/edit drawer):**
   - Available to all authenticated roles (`steward`, `master_smith`, `smith`, `patron`).
   - Filter bar for `active` (All / Active / Inactive), `rank`, `availability`, and `specialty`.
   - Clicking a smith opens a detail/edit drawer:
     - `steward` / `master_smith` can edit `display_name`, `rank`, `specialties`, `bio` (`PATCH /v1/smiths/{id}`) and `availability` (`PUT /v1/smiths/{id}/availability`) on active smiths.
     - `smith` can update their *own* availability.
     - Inactive smiths clearly display read-only state (matching `409 Conflict` backend rule).
3. **My Workbench (`/me`):**
   - Shows caller's account details (`GET /v1/auth/me`) and role badges.
   - For `smith` / `master_smith`: displays their Forge Smith profile (`GET /v1/smiths/me`) with one-click availability switcher (`available`, `forging`, `resting`, `unavailable`).
4. **Steward Identity Console (`/admin/identities`):**
   - Guarded to `steward` role only (non-stewards redirected to `/smiths`).
   - Paginated/filterable table (`GET /v1/identities?status=&role=`).
   - **Onboard Identity modal** (`POST /v1/identities`): email, display name, password, role checkboxes; displays an event-sync toast (*"Identity created — syncing to Forge Roster..."*) and invalidates `smiths` query cache shortly after when `smith` or `master_smith` is assigned.
   - **Manage Roles modal** (`PUT /v1/identities/{id}/roles`): role checkboxes, surfaces `409` last-steward guard cleanly.
   - **Deactivate dialog** (`POST /v1/identities/{id}/deactivate`): optional reason, surfaces `409` last-steward guard cleanly.
5. **Materials Vault (`/materials`):**
   - Available to all authenticated roles; displays catalog cards with rarity and low-stock indicators (`GET /v1/materials`).
   - `steward` / `master_smith` can create materials (`POST /v1/materials`) and record restocks/adjustments (`POST /v1/materials/{id}/adjustments`).
   - Forge staff (`steward`, `master_smith`, `smith`) can inspect append-only stock movement history (`GET /v1/materials/{id}/movements`) and active/historical reservations (`GET /v1/materials/reservations`).
6. **Service Health Pill (Sidebar/Footer):**
   - Polls `/health/identity`, `/health/smiths`, and `/health/materials` periodically and shows live green/amber status dots for Go, Rust, and Swift services.

## 6. Acceptance Criteria

- [x] `GET /v1/identities` passes Go unit tests (`go test -race ./...`) and live Compose integration tests (`-tags=integration`).
- [x] `rivendell-forge-web` passes `make gen-api`, `make typecheck`, `make lint`, and `make test` (Vitest + RTL) cleanly inside `node:22-alpine`.
- [x] `podman-compose up -d --build` boots `postgres`, `nats`, `identity`, `smiths`, `web`, and `gateway` on `http://localhost:8080` with all healthchecks green.
- [x] End-to-end smoke verification through `http://localhost:8080`: login as seeded steward (`elrond@rivendell.elf`), list identities, create a smith, observe auto-provisioning on `/v1/smiths`, and confirm `X-Request-Id` flows across gateway and services.
