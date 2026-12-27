# Microfrontend Contracts (`contracts/mfe/`)

Canonical frontend contracts shared between the Staff Console Host (`rivendell-forge-web`) and independent Microfrontend Remotes (`rivendell-forge-mf-*`), per [ADR 0013](../../docs/adr/0013-microfrontends-architecture.md) and [Spec 007](../../specs/007-microfrontends.md).

## Files

| File | Purpose |
| --- | --- |
| [`forge-shell-v1.d.ts`](forge-shell-v1.d.ts) | Versioned TypeScript module declarations for Host-exposed `forge_shell/{auth,toast,api,ui,bridge}` federated modules *(imperative `bridge` frozen pending Slice 15 retirement per ADR 0016)* |
| [`twilight-forge-theme.css`](twilight-forge-theme.css) | Dark Elven Twilight Forge Tailwind CSS v4 `@theme` design tokens shared across Host and all Remotes |
| [`mfe-css-layers.ts`](mfe-css-layers.ts) | Zero-dependency Vite plugin hoisting Tailwind v4 responsive `@media` & `@media (hover: hover)` rules into ordered CSS cascade layers (`utilities < bp-sm .. bp-2xl < bp-hover`) so independently loaded MFE stylesheets never clobber responsive layout rules |
| [`stryker-jsx-ignorer.mjs`](stryker-jsx-ignorer.mjs) | Zero-dependency StrykerJS custom ignorer plugin (`jsx-ui-attributes`) suppressing mutations on purely visual JSX attributes (`className`, `style`, SVG paths, `placeholder`) while keeping `StringLiteral` active on RBAC roles, HTTP methods, CSRF headers, and API paths |

## Syncing Into Frontend Repos

Mirroring `buf generate` (Protobuf) and `make gen-api` (OpenAPI), each frontend repository runs `make gen-contracts` to copy these files into its committed `src/contracts/` directory so `Containerfile` builds stay 100% self-contained with zero parent-directory context.
