# ADR 0009: Web UI and Single-Origin Gateway Baseline

- **Status:** Accepted *(Amended: Web UI evolved to Microfrontends in Slice 7 by [ADR 0013](0013-microfrontends-architecture.md) & [ADR 0016](0016-standardize-mfes-on-react-retire-wasm-crud.md); Caddy gateway replaced in Slice 9 by [ADR 0014](0014-edge-gateway-and-lean-bff.md))*
- **Date:** 2026-12-13

> [!NOTE]
> **Historical Record (Amended):** This ADR documents the Slice 3 baseline. In Slice 7, `rivendell-forge-web` evolved into a Module Federation App Shell with rootless Rust `static-web-server` containers ([ADR 0013](0013-microfrontends-architecture.md), standardized on React 19/TS in [ADR 0016](0016-standardize-mfes-on-react-retire-wasm-crud.md)). In Slice 9, the Caddy reverse proxy (`infra/caddy/`) was replaced by the unified Rust Edge Gateway & Lean BFF (`rivendell-forge-gateway`, [ADR 0014](0014-edge-gateway-and-lean-bff.md)). The original Slice 3 decision text is preserved below.

## Context

With `rivendell-forge-identity` (Go) and `rivendell-forge-smiths` (Rust) running end-to-end with Transactional Outbox and `FORGE_DLQ`, we are ready for Slice 3: a browser-based Forge Web UI behind a single-origin gateway. We want a lean, contract-driven frontend that mirrors our backend standards (polyrepo isolation, OpenAPI codegen, zero host toolchain clutter, and swappable infrastructure) while staying fun to evolve across future domain services (`commissions`, `materials`, `workshop`, `lorekeeper`).

## Decision

1. **Single-Origin Reverse Proxy Gateway (`infra/caddy/Caddyfile`, `:8080`):**
   - Use **`caddy:2-alpine`** in `rivendell-forge-docs/infra/compose.yml` as a pure reverse proxy—zero custom gateway code, zero JSON body rewriting.
   - Route `/v1/auth/*` and `/v1/identities/*` → `identity:8081`, `/v1/smiths/*` → `smiths:8082`, `/health/identity` → `identity:8081/readyz`, `/health/smiths` → `smiths:8082/readyz`, and `/*` → `web:80`.
   - Inject/preserve `X-Request-Id` (`{http.request.uuid}` when absent) on every upstream request so correlation flows cleanly across Gateway → Go/Rust JSONL logs → NATS `EventMetadata`.
   - Because the gateway performs only standard path routing and header propagation, it remains 100% swappable later with Kong, Envoy, Traefik, NGINX, or a custom Go gateway without changing frontend or backend contracts.
2. **Polyrepo Frontend Stack (`rivendell-forge-web`):**
   - Create a dedicated sibling repository **`rivendell-forge-web`** producing a self-contained static SPA OCI image (`node:22-alpine` builder → `caddy:2-alpine` static file server on `:80` with SPA `try_files` fallback).
   - Use **React + TypeScript + Vite + Tailwind CSS v4 + TanStack Query**.
   - Generate TypeScript API schemas directly from `rivendell-forge-docs/openapi/{identity,smiths}-v1.yaml` via **`openapi-typescript`** + **`openapi-fetch`** (the REST equivalent of `buf generate` for Protobuf)—no hand-written divergent API DTOs.
3. **Containerized Toolchain & Testing:**
   - Provide `Makefile` targets (`gen-api`, `typecheck`, `lint`, `test`, `dev`, `build-image`) running inside `docker.io/library/node:22-alpine` via Podman so no local Node/pnpm installation is required on the host.
   - Enforce strict TypeScript (`tsc --noEmit`), ESLint, and fast **Vitest + React Testing Library** tests covering auth token rotation, RBAC route guards, Smith profile management, and Steward identity workflows.
4. **Visual Direction:**
   - Adopt a cohesive **Dark Elven Twilight Forge** theme using custom Tailwind v4 design tokens (deep twilight slate/obsidian surfaces, mithril-silver typography, ember-gold & emerald accents) with lightweight custom components.

## Consequences

- Single origin (`http://localhost:8080`) eliminates CORS hacks in both `identity` and `smiths`.
- OpenAPI specs in `rivendell-forge-docs/openapi/` become machine-enforced contracts on both server and browser sides.
- Adding future services (`commissions`, `materials`, `lorekeeper`) requires only adding one Caddy route block and one `openapi-typescript` generation target.
