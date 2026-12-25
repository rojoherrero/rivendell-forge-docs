# ADR 0016: Standardize Staff Console Microfrontends on React 19 / TypeScript (Retire WASM CRUD UIs)

- **Status:** Accepted
- **Date:** 2026-12-25
- **Amends:** [ADR 0013](0013-microfrontends-architecture.md) (retires WebAssembly for CRUD microfrontends; keeps `@module-federation/vite` + React 19 / TypeScript + rootless `static-web-server` v3)

## Context

In Slice 7 ([ADR 0013](0013-microfrontends-architecture.md)), `rivendell-forge-web` added a zero-React `ForgeShellBridge` + `<ImperativeRemoteMount>` alongside React `@module-federation/vite` remotes, and Slice 8.2 implemented `rivendell-forge-mf-commerce` in **Go 1.27 + WebAssembly** (`GOOS=js GOARCH=wasm`).

Although `mf-commerce` succeeded in proving framework-agnostic MFE mounting with zero npm dependencies and 97.3% unit coverage, real-world experience showed that WebAssembly is a poor fit for standard CRUD tables, filters, forms, and modals:

1. **Duplicate UI & CSS tax:** Shared improvements to `forge_shell/ui` (`ModalShell`, badges, focus/Escape handling) propagate automatically to React remotes (`mf-inventory`, `mf-workforce`), while `mf-commerce` must hand-duplicate CSS (`base.css`, `overlays.css`) and `html/template` markup via `innerHTML` re-renders.
2. **Bundle weight & ergonomics:** Shipping a multi-MB Go WASM runtime (`17.2 MB` image vs `~9.8 MB` for React remotes) to render CRUD views adds payload overhead without compute benefit, and adding Slice 16 **Treasury / Billing** (invoices, deposits, refunds, ledgers) on `syscall/js` + `innerHTML` would compound that friction.
3. **Right tool for the job:** WebAssembly's genuine strength is **client-side CPU-heavy compute** (e.g., interactive canvas/SVG schematic rendering, local PDF generation, client indexing/crypto) — not replacing React for business CRUD UIs.

## Decision

1. **Standardize all Staff Console Microfrontends on React 19 / TypeScript (`@module-federation/vite`):**
   - All new Staff Console MFE views (`treasury`, `procurement`, `lorekeeper`, etc.) use React 19 + TypeScript + Vite Module Federation sharing `forge_shell/*` and `twilight-forge-theme.css`.
2. **Freeze Go + WASM CRUD UIs Immediately:**
   - Do **not** build new CRUD microfrontends in WebAssembly.
   - `rivendell-forge-mf-commerce` enters **maintenance-only mode** (critical bug/contract fixes only; skip non-essential WASM refactoring during Slice 10) until rewritten.
3. **Schedule Dedicated Rewrite of `rivendell-forge-mf-commerce` in React 19 / TypeScript (Slice 14):**
   - Schedule the rewrite of `rivendell-forge-mf-commerce` in [dev/roadmap.md](../../dev/roadmap.md) as its own full slice — **Slice 14** (completing the stack-consolidation sequence alongside Slice 12 `materials` and Slice 13 `identity`, ahead of Slice 15 `portal` and Slice 16 `treasury`).
   - Rewrite `rivendell-forge-mf-commerce` in-place from Go + WASM to React 19 / TypeScript (`@module-federation/vite`, `openapi-typescript`, TanStack Query, `forge_shell/ui`, rootless `static-web-server` v3) preserving 100% Staff Commissions functionality and laying the clean foundation for Slice 16 Treasury views.
   - Retire the unused `ForgeShellBridge` / `<ImperativeRemoteMount>` / `forge_shell/bridge` plumbing from `rivendell-forge-web` and `contracts/mfe/forge-shell-v1.d.ts` once `mf-commerce` is rewritten (no non-React remotes remain).
4. **Reserve WebAssembly Strictly for Focused Compute Modules (Planned in Slice 16):**
   - Keep WebAssembly in the platform strictly where it excels — as a small, pure compute module loaded inside React/portal views, starting with **Slice 16 client-side PDF invoice generation** (Rust + WASM) for patrons in `rivendell-forge-portal` and staff in `rivendell-forge-mf-commerce`.

## Consequences

- **Positive:** Unifies 100% of the Staff Console on one component library (`forge_shell/ui`), one theme pipeline, and one test/lint/coverage toolchain (Vitest + ESLint + TypeScript); cuts `mf-commerce` container footprint from ~17.2 MB to ~9.8 MB; simplifies `rivendell-forge-web` once `ForgeShellBridge` is retired in Slice 14.
- **Trade-off:** `mf-commerce` stays running on Go + WASM temporarily through Slices 10–13, and Slice 14 incurs a dedicated one-time React rewrite before Slice 15 (`portal`) and Slice 16 (`treasury`).
