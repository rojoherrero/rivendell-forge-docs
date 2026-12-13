# Slice 3 Design Decisions — Gateway & Forge Web UI

> **Status:** Agreed via `/grill-me` (2026-12-13) — ready to formalize into ADR 0009 + `specs/003-gateway-and-web-ui.md`.

## 1. Locked Architecture & Stack

| Area | Decision |
| --- | --- |
| **Repo topology** | New sibling polyrepo `rivendell-forge-web` (matching ADR 0002), independently buildable as a slim static OCI image (`node:22-alpine` → `caddy:2-alpine` non-root). |
| **Frontend stack** | **React + TypeScript + Vite + Tailwind CSS v4 + TanStack Query**. |
| **API contract client** | Generated TypeScript types & typed client from `rivendell-forge-docs/openapi/{identity,smiths}-v1.yaml` using **`openapi-typescript` + `openapi-fetch`** (mirrors `buf generate` for Protobuf). |
| **API Gateway** | Thin **Caddy** reverse proxy (`infra/caddy/Caddyfile`, port `:8080`) in `infra/compose.yml` — pure path routing + `X-Request-Id` header injection, zero custom gateway code, zero JSON body rewriting (100% swappable with Kong/Envoy/Traefik/custom Go gateway later). |
| **Toolchain & workflow** | **Containerized Node 22** via `Makefile` targets (`make gen-api`, `make typecheck`, `make test`, `make dev`) using `docker.io/library/node:22-alpine` — zero Node/pnpm install required on host. |
| **Testing pyramid** | Strict `tsc --noEmit` + ESLint + **Vitest + React Testing Library** (auth refresh single-flight, RBAC route guards, Smith profile edit, Steward console actions). |
| **Visual aesthetic** | **Dark Elven Twilight Forge** (deep slate/obsidian surfaces, mithril-silver typography, ember-gold & emerald accents, clean custom Tailwind v4 components). |

## 2. Gateway Routing (`:8080`, Single Origin — Zero CORS Hacks)

```mermaid
flowchart LR
    Browser["Browser (:8080)"] --> Gateway["Caddy Gateway (:8080)\nInjects X-Request-Id"]
    Gateway -->|"/v1/auth/*, /v1/identities/*"| Identity["identity:8081 (Go)"]
    Gateway -->|"/v1/smiths/*"| Smiths["smiths:8082 (Rust)"]
    Gateway -->|"/health/identity -> /readyz"| Identity
    Gateway -->|"/health/smiths -> /readyz"| Smiths
    Gateway -->|"/*"| Web["web:80 (Static SPA)"]
```

## 3. Small Backend Prerequisite (`rivendell-forge-identity`)

- Add steward-only paginated **`GET /v1/identities`** (`status`, `role`, `limit`, `offset`) returning `{ items, total, limit, offset }` (matching `GET /v1/smiths`) to `rivendell-forge-identity`, `openapi/identity-v1.yaml`, and `bruno/identity-v1` so the Steward Identity Console has a real filterable user directory.

## 4. Role-Aware Screens (Slice 3 MVP)

1. **Sign In (`/login`)** — Email/password login (`POST /v1/auth/login`), single-flight silent token refresh (`POST /v1/auth/refresh`), logout (`POST /v1/auth/logout`), and session hydration (`GET /v1/auth/me`).
2. **Forge Roster (`/smiths` & detail drawer)** — All authenticated roles; filter by active, rank, availability, and 7 forge specialties. `steward`/`master_smith` can enrich profiles (`PATCH /v1/smiths/:id`) and change availability; `smith` can change their own availability.
3. **My Workbench (`/me`)** — Personal profile (`GET /v1/smiths/me`) + one-click availability switcher (`Available` / `Forging` / `Resting` / `Unavailable`) for workers, and account summary for `steward`/`patron`.
4. **Steward Identity Console (`/admin/identities`)** — `steward` only; filterable identity directory (`GET /v1/identities`), onboard user (`POST /v1/identities`), edit roles (`PUT /v1/identities/:id/roles`), deactivate with reason (`POST /v1/identities/:id/deactivate`, surfacing last-steward guard), plus an eventual-consistency sync toast when creating/promoting a worker role.
5. **Service Health Indicator** — Compact sidebar/footer pill polling `/health/identity` and `/health/smiths`.

## 5. Planned Execution Order

1. Write **ADR 0009** (Web UI & Gateway Baseline) and **`specs/003-gateway-and-web-ui.md`** in `rivendell-forge-docs`.
2. Add steward-only `GET /v1/identities` to `rivendell-forge-identity` + `openapi/identity-v1.yaml` + `bruno/identity-v1` (with unit & integration tests).
3. Add `infra/caddy/Caddyfile` + `gateway` & `web` services in `infra/compose.yml` + end-to-end `X-Request-Id` propagation check.
4. Create & implement `rivendell-forge-web` (OpenAPI codegen, auth client, role-aware screens, Dark Elven Twilight Forge UI, Vitest suite, multi-stage `Containerfile`) and verify end-to-end on `http://localhost:8080`.
