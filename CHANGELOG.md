# Changelog — `rivendell-forge-docs`

## 2026-12-31 — Slice 12 Complete: Rewrite `rivendell-forge-materials` in Rust & Retire Swift (`#4`, `#24`–`#29`)

### Summary of Changes
- **Waves 1–5 — Rust Rewrite & Swift Retirement (`rivendell-forge-materials`, `#24`–`#28`, PRs `#1`–`#5`):**
  - Rewrote `rivendell-forge-materials` in-place from Swift 6 (`Hummingbird 2` / `grpc-swift-2` / `postgres-nio`) to **Rust** (`tokio` + `axum` `:8083` + `tonic` `:9093` + `sqlx` runtime Postgres + embedded migrations + `async-nats` + `prost` + pure-Rust OTel `0.33` OTLP/HTTP, per ADR 0007 & ADR 0015), keeping 100% REST, gRPC, Postgres, NATS JetStream (`FORGE_MATERIALS`), ADR 0011 layered config, and OTel parity with **zero changes** to `commissions`, `gateway`, `mf-inventory`, or `web`.
  - Retired all legacy Swift files (`Package.swift`, `Package.resolved`, `Sources/`, `Tests/`), replaced `Containerfile` with static `musl` → `gcr.io/distroless/static-debian12:nonroot` (**10.8 MB**), wired `make run-local` (Slice 21 / ADR 0017), added `#[ignore]` live Postgres + NATS integration suite (`tests/integration.rs`), and passed all Rust QA gates (**87** unit tests, **92.2%** coverage, **91.7%** mutation score via `cargo-mutants` with **0** timeouts, `clippy --all-targets -- -D warnings` clean).
- **Wave 6 — Full-Stack E2E Verification, Swift Doc Retirement & Closeout (`rivendell-forge-docs`, `#29`):**
  - Retired Swift badge/stack references in `README.md` (synced `rivendell-forge-materials` badges: `92.2%` coverage, `91.7%` mutation), updated `AGENTS.md`, `specs/004-materials-service.md` (Rust implementation), `specs/006-opentelemetry-observability.md`, `infra/postgres/init/01-init-schemas.sh`, and `roadmap.md` (marked Slice 12 Complete, promoted **Slice 13 — Rewrite `rivendell-forge-identity` in Rust (`#5`)** to Up Next), and appended Slice 12 learnings to `retrospectives.md`.

### Verification
- **Prod + Observability Full-Stack E2E (`infra/up.sh --prod --observability --reset`):**
  - All 13 containers healthy; `localhost/rivendell-forge_materials:latest` built at **10.8 MB**; verified OpenBao `secrets_materials` read-only mount (`0400` `db_password` only); `/bff/health` `4/4` ok; BFF cookie login + CSRF `403` guard; 6 seeded starter materials (including low-stock `noldorin_moonstone` `6/8`); REST CRUD (`POST`/`GET`/`PATCH`), restock/adjustments, `409 Conflict` negative-stock guard, and 3 append-only audit movements through `gateway :8080`.
  - **Go `commissions` → Rust `materials` gRPC `:9093` full lifecycle:** Verified `FORGE_SMITHS` projection, Flow A (`check-materials` → `approve` → `start` → `complete`), Flow B (`approve` → `cancel` releasing stock), and Flow C (`approve` with 3s TTL → Rust `ReservationSweeper` expiry → `FORGE_MATERIALS` outbox → `commissions` `materials_expired` → re-approve `:v2`).
  - **Grafana Tempo & Loki:** Verified unified 8-span `approve` and `cancel` traces (`gateway → commissions → materials gRPC :9093 → outbox PRODUCER → NATS → commissions CONSUMER`), 3-span TTL expiry → `materials_expired` trace, 17 low-cardinality `materials` span names with **0** `/healthz`/`/readyz` spans, correlated Loki OTLP logs (`opentelemetry 0.33.1`, `trace_id`/`span_id`), and matching local JSONL logs (`infra/logs/materials-2026-12-31.log`, `0` ERROR lines, `url=[REDACTED]`).
- **Default Local No-Op Mode & Host `make run-local` (`infra/up.sh --no-build` & `--deps-only`):**
  - Switched seamlessly to `--local` no-op mode: Rust `sqlx::migrate!` idempotently overlaid existing Swift-created `postgres_data_local` schema with zero errors; `/bff/health` `4/4`, 6 seeded materials, Grafana `:3000` unreachable, `otel={endpoint=disabled}`, zero OTLP errors.
  - Verified native `rivendell-forge-materials` `make run-local` against `infra/up.sh --deps-only` (`http://127.0.0.1:8083/readyz` → `{"status":"ok"}`) followed by clean `infra/down.sh`.

---

## 2026-12-29 — Slice 21 Complete: Environment-Scoped Boot Modes (`--local` / `--prod`) & Selective Local Dev

### Summary of Changes
- **Waves 1–2 — Architecture, Spec, Overlays & Scripts (`rivendell-forge-docs`, `#31`, `#32`, PR `#38`):**
  - Added **ADR 0017** (`adr/0017-environment-scoped-boot-modes.md`, extending ADR 0011) and **Spec 010** (`specs/010-environment-boot-modes.md`).
  - Split `infra/compose.yml` into a secrets-agnostic base with auto-detected `${FORGE_WORKSPACE_DIR:-../..}` build contexts plus `infra/compose.local.yml` *(default, zero OpenBao, deterministic dev DB passwords, bind-mounted gitignored `infra/.local-secrets/`, isolated `*_local` volumes)* and `infra/compose.prod.yml` *(OpenBao + `openbao-init` + 6 `tmpfs` `/run/secrets` volumes + isolated `*_prod` volumes)*.
  - Upgraded `infra/up.sh` with `--local` *(default)* / `--prod` (aliases `--env local|prod`), orthogonal `--observability`, `--deps-only`, `--service <name>` / positional selective boot, idempotent `0600` `.local-secrets/` key generation (Ed25519 PKCS#8 PEM + 32-byte AES-256-GCM session key), and mode-scoped `--reset`.
  - Upgraded `infra/down.sh` to detect active overlays/profiles cleanly with zero benign `no such container` stderr noise and `--reset --local|--prod|--all`.
  - Updated `infra/bao-token.sh`, `infra/.env.example`, `.gitignore`, `infra/README.md`, and `infra/postgres/README.md`.
- **Waves 3–6 — Per-Repo `make run-local` Targets (`#33`–`#36`):**
  - Added `make run-local`, README docs, and CHANGELOG entries in parallel across `rivendell-forge-identity` (PR `#1`), `rivendell-forge-smiths` (PR `#2`), `rivendell-forge-commissions` (PR `#3`, also fixed hardcoded `2026-12-27` clock in `jwks_bounds_test.go`), and `rivendell-forge-gateway` (PR `#2`). Frozen Swift `rivendell-forge-materials` intentionally left untouched ahead of Slice 12's Rust rewrite.
- **Wave 7 — E2E Verification & Closeout (`#37`):**
  - Finalized `specs/010-environment-boot-modes.md`, marked Slice 21 Complete and restored **Slice 12 (`rivendell-forge-materials` in Rust, `#4`)** as Up Next in `roadmap.md`, and appended Slice 21 learnings to `retrospectives.md`.

### Verification
- **Local mode (`./up.sh --no-build`):** All 11 containers healthy with zero OpenBao; `GET /bff/health` 4/4 healthy; steward login (`POST /bff/auth/login`) succeeded and persisted across `podman restart rivendell-forge_identity_1 rivendell-forge_gateway_1` (`GET /bff/auth/session` returned `200`).
- **Seamless mode switching without `--reset`:** Switched `local` → `./up.sh --prod --observability --no-build` (OpenBao initialized/unsealed, Grafana `13.4.0` ok, `/bff/health` 4/4, steward login succeeded on isolated `postgres_data_prod`) → `./up.sh --no-build --service smiths` (only `postgres`, `nats`, `identity`, `smiths` booted; `identity` & `smiths` `/readyz` ok on isolated `postgres_data_local`) → `./down.sh` (exit `0`, spotless output).
- **Host-native `make run-local` (`./up.sh --deps-only`):** Live-verified all 4 active backend services (`identity` `:8081/readyz` + `/.well-known/jwks.json`, `smiths` `:8082/readyz`, `commissions` `:8084/readyz`, `gateway` `:8080/healthz`).

---

## 2026-12-27 — Slice 11 Complete: Polyglot Mutation Testing (`cargo-mutants`, `gremlins`, `StrykerJS`) & GitHub Project Workflow

### Summary of Changes
- **Wave 0 — Shared Automation & Contracts:** Added `scripts/update-mutation-badge.sh` + `scripts/test-update-mutation-badge.sh` (supporting `cargo-mutants`, `gremlins`, and `StrykerJS` with `--min-score 85` gate) and published shared `contracts/mfe/stryker-jsx-ignorer.mjs` (`jsx-ui-attributes` custom StrykerJS ignorer).
- **Wave 1 — Rust Backends (`cargo-mutants`):** Wired `.cargo/mutants.toml`, `make mutants`, and `make mutants-diff` across `rivendell-forge-gateway` (**79.9% → 95.9%** mutation, **90.0%** coverage, 0 timeouts) and `rivendell-forge-smiths` (**97.0% → 100.0%** mutation, **87.1%** coverage, 0 timeouts).
- **Wave 2 — Go Backend (`gremlins`, Ticket `#17` / `commissions#2`):** Wired `.gremlins.yaml`, `make mutants`, and `make mutants-diff` in `rivendell-forge-commissions` (**78.1% → 97.7%** efficacy, **87.6%** coverage, 0 timeouts, integration & OCI image green).
- **Wave 3 — TypeScript / React Frontends (`StrykerJS 10.2.0`, Tickets `#18`–`#20`):** Wired containerized `StrykerJS` (`concurrency: 4`, synced `stryker-jsx-ignorer.mjs`), `make mutants`, and `make mutants-diff` in parallel across `rivendell-forge-web` (**93.2%** mutation, **99.7%** coverage, 0 timeouts), `rivendell-forge-mf-inventory` (**51.8% → 98.2%** mutation, **100.0%** coverage, 0 timeouts), and `rivendell-forge-mf-workforce` (**51.5% → 95.5%** mutation, **99.9%** coverage, 0 timeouts).
- **GitHub Project `#4` & Worktree / PR Workflow:** Created centralized cross-repo GitHub Project board (`The Forge of Rivendell #4`), added `scripts/worktree.sh` (`.worktrees/<short-repo>-<issue>` + `.worktrees/rivendell-forge-docs` symlink), slimmed `roadmap.md` into a lightweight architecture & milestone index (PR `#22`), and retired completed `plans/slice-11-mutation-testing.md`.
- **Wave 4 Closeout (Ticket `#3`):** Added **Mutation** column with synced badges to `README.md`, documented the polyglot mutation standard (`>= 85%`) in `AGENTS.md`, marked Slice 11 Complete and promoted **Slice 12 (`rivendell-forge-materials` in Rust, `#4`)** as Up Next in `roadmap.md`, and appended Slice 11 learnings to `retrospectives.md`.

### Verification
- All 6 active repositories pass full lint/vet/typecheck, unit tests, `make coverage` (`>= 85%`), `make mutants` (`>= 85%`, **0 timeouts**), `make mutants-diff`, integration tests (`smiths`, `commissions`), and `make build-image`.

---

## 2026-12-26 — Slice 10 Wave 4 & Slice 10 Complete: Docs, Infra, Bruno & Live Full-Stack E2E Verification

### Summary of Changes
- **Hub Docs, Infra, OpenAPI, ADRs & Specs (`rivendell-forge-docs`):**
  - Synced all 9 coverage badges in `README.md`, updated repo tree and bootstrap steward note, and updated `AGENTS.md` (`contracts/mfe/`, `infra/compose.test.yml`, `scripts/go-cover-html/`, ADR 0015/0016 policies).
  - Updated `infra/{README.md,.env.example,compose.yml,openbao/init.sh,postgres/README.md}` (removed stale Caddy references, added `COMMISSIONS_DB_USER` / `commissions_user`, listed all 6 `tmpfs` secret volumes and accurate log file paths).
  - Updated all 4 `openapi/*-v1.yaml` server blocks to reference `rivendell-forge-gateway` (`http://localhost:8080`).
  - Added concise amendment/status banners to historical ADR 0009 and completed Specs `001`/`003`/`004`/`006`/`007`/`008` and aligned forward-looking slice numbers across specs and `notes/` docs.
- **Bruno Collections (`bruno/`):** Rewrote `bruno/README.md` (relative paths, `./up.sh --reset`, all 5 collections), created `bruno/gateway-v1/` (9-step Edge Gateway & BFF suite covering `/bff/health`, fail-fast `401`, `HttpOnly` cookies, CSRF `403` vs `204`), and made `bruno/commissions-v1/` self-contained on a fresh stack via `03-onboard-smith.bru`.
- **Sibling Repo README Drift:** Cleaned stale Caddy, pre-BFF, static-Caddy, and old slice-number references across `commissions`, `web`, `mf-inventory`, `materials`, and `mf-commerce` (`mf-workforce`, `gateway`, `smiths`, and `identity` verified already clean).
- **Slice 10 Closeout:** Marked Slice 10 Complete and promoted **Slice 11 — Polyglot Mutation Testing** to Active in `roadmap.md`, finalized the Slice 10 review, and appended the Slice 10 Retrospective to `retrospectives.md`.

### Verification
- `sh -n infra/openbao/init.sh`, YAML parsing on `infra/compose.yml` & all 4 `openapi/*.yaml`, JSON parsing on all 5 `bruno/*/bruno.json`, and zero stale Caddy matches across live operational docs — all PASS.
- **Live Full-Stack E2E (`infra/up.sh --observability --reset`):**
  - Verified `/bff/health` (`4/4` ready), gateway `/readyz`, unauthenticated `401`, MFE entrypoints `200` (`no-cache`), BFF `HttpOnly` cookie login/session/logout, CSRF `403` rejection, direct Bearer auth, smith onboarding → `FORGE_SMITHS` projection hydration, and full `commissions` lifecycle (`submit → check-materials → approve → start → complete` + batched `GET /v1/commissions` with hydrated `assigned_smith`).
  - **Grafana Tempo:** Confirmed unified 8-span trace (`rivendell-forge-gateway SERVER → rivendell-forge-gateway CLIENT → rivendell-forge-commissions SERVER [POST /v1/commissions/{commission_id}/approve] → rivendell-forge-materials gRPC + outbox PRODUCER`), 100% low-cardinality `http.route` span names across all 7 `commissions` routes, and **0** `/healthz`/`/readyz` spans.
- **Default No-Op Mode (`infra/up.sh --no-build`):** Confirmed `/bff/health` `4/4` ready, `:3000` unreachable (`URLError`), `commissions` booted with `"read_header_timeout":5000000000`, `"ssl_mode":"disable"`, `"password":"[REDACTED]"`, and `"otlp_endpoint":"disabled"`, with zero post-restart OTLP errors.

### Post-E2E Browser Regression Fixes (Verified in Headless Chrome)
- **Fixed React 19 + React Router v7 `startTransition` Suspense Loop (`rivendell-forge-web`):** Replaced `useMemo(() => lazy(load), ...)` with a module-level `WeakMap` cache in `src/components/RemoteRoute.tsx`, added explicit `key` props on every `<RemoteRoute>` in `src/App.tsx`, and added a `startTransition` regression test (`src/components/RemoteRoute.test.tsx`).
- **Fixed Cross-MFE Tailwind v4 Responsive Cascade Collisions (`contracts/mfe/mfe-css-layers.ts`, `web`, `mf-inventory`, `mf-workforce`):** Added `@import "tailwindcss/utilities" layer(utilities);` to remote `remote.css` files and synced a zero-dependency Vite plugin hoisting `@media (min-width: ...)` and `@media (hover: hover)` rules into globally ordered CSS cascade layers (`utilities < bp-sm < bp-md < bp-lg < bp-xl < bp-2xl < bp-hover`).
- **Verified Live in Headless Chrome (`1440×900`):** Full click-through `/login` → `/smiths` → `/materials` → `MaterialDetailModal` → `/commissions` → `/me` → `/admin/identities` → `/smiths` + `ServiceHealthPill` popover with zero JS exceptions, exact `288px` sticky sidebar, intact responsive grids/filters across all transitions, and `0` console/network errors.

---

## 2026-12-26 — Slice 10 Wave 3 Complete: UI/UX Consistency, Centered Detail Modals & MFE Hardening

### Summary of Changes
- **Shared MFE Contracts (`contracts/mfe/`):**
  - Added `--color-mithril-400: #7f92ac` to `twilight-forge-theme.css`.
  - Upgraded `ModalShellProps` (`size?: "md" | "lg" | "detail"`, `titleAdornment?: ReactNode`), removed `DrawerShell`/`DrawerShellProps`, added `AuthUser.deactivated_at`, and updated `authorizedFetch` JSDoc for Slice 9 BFF cookies/CSRF in `forge-shell-v1.d.ts` & `README.md`.
- **Host App Shell (`rivendell-forge-web`):** Upgraded `ModalShell` (Escape/backdrop close, scroll lock, sticky header + scrollable body), retired `DrawerShell`, made `Layout.tsx` sidebar sticky with extracted top-right `ServiceHealthPill` popover (no language suffixes), polished `/login` into an editorial Staff Console entryway (password toggle + collapsible dev access with one-click fill), extracted `src/api/bff.ts` (dropping dead `identityClient`), cleared `ToastContext` timers on unmount, and added `dev` to `.containerignore` (**27/27** tests, **98.3%** lines, max file **235 LOC**).
- **Inventory MFE (`rivendell-forge-mf-inventory`):** Synced contracts, converted `MaterialDetailDrawer` → two-column `MaterialDetailModal` + `StockAdjustmentPanel`, dropped `"· Swift + gRPC"` eyebrow copy, and added BFF `credentials: "same-origin"` + `X-Forge-CSRF: 1` parity to standalone dev stubs (**6/6** tests, **97.74%** lines, max file **262 LOC**).
- **Workforce MFE (`rivendell-forge-mf-workforce`):** Synced contracts, converted `SmithDetailDrawer` (337 LOC) → SRP-split two-column `SmithDetailModal` (`SmithAvailabilityPanel`, `SmithProfileForm`), cleared `IdentitiesPage` sync timers on unmount, and added BFF/CSRF parity to standalone dev stubs (**14/14** tests, **97.48%** lines, max file **231 LOC**).
- *(Frozen Go+WASM `rivendell-forge-mf-commerce` intentionally skipped per ADR 0016 pending Slice 14 React rewrite.)*

### Verification
- Verified zero `DrawerShell` references remain across `contracts/mfe/`, `web`, `mf-inventory`, and `mf-workforce`.
- Passed `make typecheck`, `make lint`, `make coverage` (≥ 97% across all 3 repos), `make build`, and `make build-image` on `rivendell-forge-web`, `rivendell-forge-mf-inventory`, and `rivendell-forge-mf-workforce`.

---

## 2026-12-26 — Slice 10 Wave 2 Complete: Go Backend Hardening, Identity Security Patch & Readable Go HTML Coverage

### Summary of Changes
- **Readable Go HTML Coverage Generator (`scripts/go-cover-html/`):**
  - Built a multi-file, zero-dependency Go stdlib HTML coverage report generator (`go.mod`, `main.go`, `model.go`, `parser.go`, `render.go`, `render_source.go`, `styles.go`, `templates.go`, plus `parser_test.go` and `render_test.go`; all files ≤ 256 LOC).
  - Parses `set`/`count`/`atomic` coverprofiles with accurate `-coverpkg` block merging (matching `go tool cover -func` to `0.0%` delta), strips module prefix from `go.mod`, and outputs self-contained `prefers-color-scheme` dark/light `coverage/index.html` (summary cards, grouped package/file tables with coverage bars) plus per-file highlighted source pages under `coverage/files/...` while preserving `coverage/coverage.out` and `update-coverage-badge.sh`.
- **Infra Config Lockstep (`infra/config/commissions.yaml`):** Updated `database.sslmode` → `database.ssl_mode` for ADR 0011 parity with `identity.yaml` and `smiths.yaml`.
- **`rivendell-forge-commissions` (Go):** Completed full Wave 2 hardening — H4 graceful shutdown order + `server.read_header_timeout: 5s`, NATS DLQ `MaxDeliver+3` retry cushion + `NakWithDelay` + `cc.Drain()`/`cc.Closed()`, read-only repo ports + `GetByIDForUpdate`/`GetByReservationIDForUpdate` + `ANY($1::uuid[])` N+1 batching, compensating `ReleaseReservation` `WithoutCancel` + patron cancel TOCTOU re-check + post-gRPC reconciliation `ERROR` logs, HTTP 500 logging + redacted `/readyz` + trailing JSON guard + OTel `req.Pattern`/`http.route`/`forge.request_id`, ADR 0011 config parity, JWKS single-flight + `io.LimitReader`, rune/overflow guards, sealed `domain.DomainEvent`, pruned unused `identity/v1` proto, and `go-cover-html` Makefile wiring (**87.0%** coverage, max file **286 LOC**, `make test-integration` & `make build-image` green).
- **`rivendell-forge-identity` (Go — On Hold Pending Slice 13 Rust Rewrite):** Applied surgical security patch only — precomputed dummy Argon2id hash verification on `ErrNotFound` login timing guard, `jwt.WithExpirationRequired()` + nil-claim guards on `VerifyAccessToken`, and `go-cover-html` Makefile wiring (**83.7%** coverage, `make test-integration` & `make build-image` green).

### Verification
- `go -C scripts/go-cover-html vet ./...` & `test -race ./...` — PASS.
- `rivendell-forge-commissions`: `make vet`, `make test`, `make coverage` (**87.0%**), `make test-integration` (`1.212s`), `make build-image` — all PASS.
- `rivendell-forge-identity`: `make vet`, `make test`, `make coverage` (**83.7%**), `make test-integration` (`1.423s`), `make build-image` — all PASS.

---

## 2026-12-25 — Slice 10 Wave 1 Complete & Architecture Consolidation (ADR 0015 Updated, ADR 0016 Accepted)

### Summary of Changes
- **Slice 10 Wave 1 (Rust Backends):** Completed parallel hardening of `rivendell-forge-gateway` (`140139b`, 35/35 tests, **87.7%** coverage, 7.61 MB OCI image) and `rivendell-forge-smiths` (`6ceae22`, 81/81 unit + 2/2 integration tests, **87.1%** coverage, 9.85 MB OCI image), and established a **≥ 85%** minimum coverage floor across all active repos.
- **Backend Language Allocation (`ADR 0015` refined):** Locked **"Perimeter & High-Integrity Ledgers in Rust / Workflows & Integrations in Go"** — **Rust** for `gateway`, `smiths`, `materials` (Slice 12 rewrite with `tonic` gRPC), `identity` (Slice 13 rewrite), and `treasury` (Slice 16); **Go** for `commissions` and `procurement` (Slice 18).
- **ADR 0016 (`adr/0016-standardize-mfes-on-react-retire-wasm-crud.md`):** Standardized all Staff Console microfrontends on **React 19 / TypeScript (`@module-federation/vite`)**, froze Go + WASM CRUD UIs (`rivendell-forge-mf-commerce` maintenance-only pending its own dedicated **Slice 14** React rewrite & `ForgeShellBridge` retirement), and reserved future WASM strictly for focused client-side compute modules.
- **Roadmap Finalized (Slices 11–19):** Scheduled **Slice 11 — Polyglot Mutation Testing** (`cargo-mutants`, `gremlins`, `StrykerJS`), **Slice 12 — `materials` (Rust)**, **Slice 13 — `identity` (Rust)**, **Slice 14 — `mf-commerce` (React 19/TS)**, **Slice 15 — `portal` (options logged)**, **Slice 16 — `treasury` (Rust)**, **Slice 17 — Android (+ JVM PITest)**, **Slice 18 — `procurement` (Go)**, and **Slice 19 — `lorekeeper` AI**.

---

## 2026-12-25 — Architecture Decision: Freeze Swift & Schedule `materials` Rewrite (ADR 0015)

### Summary of Changes
- **ADR 0015 (`adr/0015-consolidate-backend-to-go-and-rust.md`):** Accepted architectural decision consolidating backend microservices on **Go and Rust**, freezing Swift adoption immediately, superseding `ADR 0010`, and amending `ADR 0008`.
- **Policy & Roadmap Alignment:**
  - Marked `adr/0010-swift-service-stack-and-testing.md` as superseded and updated `adr/README.md`, `AGENTS.md`, `README.md`, and `rivendell-forge-materials/AGENTS.md` with the Swift freeze notice.
  - Updated `roadmap.md` and `README.md` to exclude Swift from `treasury` (Slice 13) and `procurement` (Slice 15), skip deep Swift refactoring of `materials` in Slice 10, schedule **Slice 11 — Rewrite `rivendell-forge-materials` in Rust or Go (Retire Swift)** (target language TBD), and renumber subsequent upcoming slices (Slices 12–16).

---

## 2026-12-25 — Slice 9 Complete: Unified Rust Edge Gateway & Lean BFF (`rivendell-forge-gateway`)

### Summary of Changes
- **Architecture & Spec:** Authored & accepted `adr/0014-edge-gateway-and-lean-bff.md`, `specs/009-edge-gateway-bff.md`, and `notes/bff-tls-and-performance-notes.md`.
- **New Polyrepo `rivendell-forge-gateway` (Rust):** Implemented unified Edge Gateway + Token-Handler BFF (`axum` + `reqwest`/`rustls` + `aes-gcm` + `jsonwebtoken` + OTel 0.33) — **86.74%** pure prod line coverage (19/19 tests), `clippy -D warnings` clean, max file **286 LOC**, **7.58 MB** `distroless` static `musl` OCI image (**3.2 MB** live RAM).
- **Infra & OpenBao (`infra/`):** Added `infra/openbao/{policies,agent}/gateway.hcl`, seeded 32-byte `secret/forge/gateway` (`session_key`) in `infra/openbao/init.sh`, added `infra/config/gateway.yaml` + `secrets_gateway` `tmpfs` volume, replaced `caddy:2-alpine` with `rivendell-forge-gateway` in `infra/compose.yml`, updated `infra/up.sh` & `infra/down.sh`, and removed obsolete `infra/caddy/`.
- **Host App Shell (`rivendell-forge-web`):** Migrated `client.ts`, `AuthContext.tsx`, and `Layout.tsx` to `/bff/auth/*`, `X-Forge-CSRF: 1`, and `/bff/health` (**96.67%** lines, 19/19 tests, zero `sessionStorage` tokens, zero changes to any MFE remote).

### Verification
- Full-stack E2E (`infra/up.sh --observability --reset`) verified on `http://localhost:8080`:
  - `/healthz`, `/readyz`, `/bff/health` (`all 4 services: true`), fail-fast `401` on protected `/v1/*` for missing/tampered tokens, `HttpOnly` AEAD cookie login/session/logout, CSRF `403`/`201`, direct Bearer `201` (no CSRF), MFE streaming & `.wasm` `immutable` + `application/wasm` headers, `429` rate limiting on `/v1/auth/login`, `0400` OpenBao `session_key` isolation, Grafana Tempo root traces (`rivendell-forge-gateway`, 0 `/healthz`/`/readyz` spans), and clean default no-op mode (`infra/up.sh --no-build`).

---

## 2026-12-25 — Slice 8.2 Complete: Go + WebAssembly Commerce MFE (`rivendell-forge-mf-commerce`) & App Shell Wiring

### Summary of Changes
- **Go + WebAssembly Commerce MFE (`rivendell-forge-mf-commerce`):**
  - Built zero-dependency Go 1.27 + WASM microfrontend (`GOOS=js GOARCH=wasm`) with pure-Go hexagonal core (`internal/domain/`, `internal/api/`, `internal/ui/` using XSS-safe `html/template`) and thin `syscall/js` bridge/DOM adapter (`internal/wasm/`, `cmd/commerce/`), achieving **97.3%** statement coverage and max file **305 LOC**.
  - Packaged on rootless Rust `joseluisq/static-web-server:3.0.0-beta.6` (`sws.toml`, **17.2 MB** OCI image, `no-cache` on `/entry.js`, `immutable` + `application/wasm` on content-hashed `/assets/commerce-<hash>.wasm`, `commerce-<hash>.css`, `wasm_exec-<hash>.js`).
- **App Shell & Gateway Wiring (`rivendell-forge-web`, `infra/`):**
  - Added `<ImperativeRemoteRoute>` (with `?retry=<attempt>` recovery), `/commissions` route, sidebar nav link, and live **Commissions (Go)** health dot (`/health/commissions`) in `rivendell-forge-web` (**95.93%** lines, **23/23** tests, **9.85 MB** SWS v3 image).
  - Wired `/mf/commerce/*` → `mf-commerce:8080` in `infra/caddy/Caddyfile` and added `mf-commerce` to `infra/compose.yml`.
- **Documentation Closeout:** Marked Slice 8 complete in `roadmap.md`, `specs/008-commissions-service.md`, `README.md`, `infra/README.md`, and appended Slice 8 learnings to `retrospectives.md`.

### Verification
- Verified full-stack boot via `infra/up.sh` on `http://localhost:8080`: all 4 `/health/*` endpoints `200`, `/mf/commerce/entry.js` `200` (`no-cache`), `/mf/commerce/assets/commerce-*.wasm` `200` (`application/wasm`, `immutable`, valid `0061736d` magic bytes), missing asset `404`, `/mf/commerce/readyz` `200`.
- Smoke-tested the live compiled Go WASM binary in Node 22 against `http://localhost:8080` authenticated as Elrond (`WASM_RENDER_OK bytes=6525`, `WASM_UNMOUNT_OK`).
- Verified failure isolation: stopping `rivendell-forge_mf-commerce_1` returns `502` on `/mf/commerce/entry.js` while `/`, `/mf/inventory/*`, and `/mf/workforce/*` stay `200`; restarting restores `200` immediately with zero Host rebuild.

---

## 2026-12-24 — Slice 8.1 Complete: Commissions Contracts, Infra Wiring & `rivendell-forge-commissions` (Go)

### Summary of Changes
- **Wave 0 Contracts:**
  - Added `proto/forge/commissions/v1/events.proto` (8 lifecycle & quote events; `buf lint` clean).
  - Added `openapi/commissions-v1.yaml` (OpenAPI 3.1.0, 11 paths, 21 schemas, locked A1 `assigned_smith_active` warning flag & A2 default `reservation_ttl_seconds: 0`).
  - Added 8-step Bruno walkthrough in `bruno/commissions-v1/`.
  - Updated `specs/008-commissions-service.md` with locked semantics and Slice 8.1 verification status.
- **Infrastructure Wiring (`infra/`):**
  - Added OpenBao policy `infra/openbao/policies/commissions.hcl`, one-shot agent `infra/openbao/agent/commissions.hcl`, updated `infra/openbao/agent/postgres.hcl` & idempotent `infra/openbao/init.sh` (including `bao kv patch` for existing `secret/forge/postgres` volumes).
  - Added `commissions_user` + `commissions` schema to `infra/postgres/init/01-init-schemas.sh` and `COMMISSIONS_DB_*` to `infra/compose.test.yml`.
  - Added `infra/config/commissions.yaml`, wired `commissions` (`:8084`, `secrets_commissions` `tmpfs` volume, `OTEL_*`, `--healthcheck`) in `infra/compose.yml`, routed `/v1/commissions*` & `/health/commissions` in `infra/caddy/Caddyfile`, updated `infra/up.sh`, `infra/down.sh`, and `infra/README.md`.
- **`rivendell-forge-commissions` (Go 1.27.5):** Implemented full hexagonal service (**80.1%** whole-repo coverage, all hand-written files ≤ 273 LOC, **26.4 MB** distroless image, `make test-integration` passing in `1.171s`).

### Verification
- Verified live full-stack E2E via `./infra/up.sh --observability --reset` against `http://localhost:8080` and Grafana LGTM (`:3000`):
  - `FORGE_SMITHS` `DeliverAll` projection hydration (`GET /v1/commissions/smiths`).
  - Live Go `otelgrpc` → Swift `:9093` `CheckAvailability`, `ReserveMaterials`, `ConsumeReservation`, and `ReleaseReservation` across happy path (`submit → check → approve → start → complete`), cancel path (`cancel → release`), TTL expiry path (`materials_expired → re-approve v2`), and deactivated smith warning (`assigned_smith_active: false`, `/start` `409 Conflict`).
  - **Tempo:** Verified unified 7-span distributed traces spanning `rivendell-forge-gateway` → `rivendell-forge-commissions` (HTTP + `otelgrpc` + outbox) → `rivendell-forge-materials` (`GRPCTracingInterceptor` `:9093` + outbox) → NATS JetStream → `commissions` `CONSUMER` span, with **0** `/healthz`/`/readyz` spans.
  - **Loki & JSONL:** Verified correlated OTLP structured logs by `trace_id` metadata matching `infra/logs/commissions-2026-12-24.log`, `0400` `secrets_commissions` isolation, and clean default no-op mode (`./infra/up.sh --no-build`).

---

## 2026-12-24 — Slice 7 Complete (7.0–7.4): Microfrontends Evolution, Dual React/WASM Bridge & SWS v3 Runtime

### Summary of Changes
- **Architecture, Spec & Versioned MFE Contracts (`adr/`, `specs/`, `contracts/mfe/`):**
  - Authored and accepted `adr/0013-microfrontends-architecture.md` (amending ADR 0009) and authored/implemented `specs/007-microfrontends.md`.
  - Published `contracts/mfe/{README.md,forge-shell-v1.d.ts,twilight-forge-theme.css}` defining both React federated SDK modules (`forge_shell/{auth,toast,api,ui}`) and the zero-React imperative WASM bridge (`forge_shell/bridge`: `ForgeShellBridge` + `mount(container, bridge) => unmount`) for Slice 8+ Rust+WASM remotes.
- **Gateway & Compose (`infra/`):**
  - Added `/mf/inventory/*` → `mf-inventory:8080`, `/mf/workforce/*` → `mf-workforce:8080`, and default `/*` → `web:8080` in `infra/caddy/Caddyfile` (keeping Caddy as the `:8080` Edge Gateway).
  - Added `mf-inventory` and `mf-workforce` services to `infra/compose.yml` alongside `web`, all packaged on rootless Rust `joseluisq/static-web-server:3.0.0-beta.6` (`sws.toml`, `USER 65532:65532`, ~9.8 MB OCI images, ~9.9 MB RAM each).
- **Polyrepo Frontend Split:**
  - `rivendell-forge-web` (Host App Shell): **22/22** tests, **95.83%** line coverage, max file **258 LOC**, `9.84 MB` image.
  - `rivendell-forge-mf-inventory` (`mf_inventory`): **5/5** tests, **97.57%** line coverage, max file **262 LOC**, `9.84 MB` image.
  - `rivendell-forge-mf-workforce` (`mf_workforce`): **11/11** tests, **96.18%** line coverage, max file **337 LOC**, `9.88 MB` image.

### Verification
- Verified all 3 frontend repos pass `make gen-api`, `make gen-contracts`, `make typecheck`, `make lint`, `make coverage` (≥ 95%), `make build`, and `make build-image`.
- Verified live full-stack E2E via `./infra/up.sh`: identical shared ESM chunk hashes between Host `index.html` and `/remoteEntry.js`, `Cache-Control: no-cache` on entrypoints and SPA routes, `Cache-Control: public, max-age=31536000, immutable` on hashed JS/CSS, single Preflight-free remote CSS bundle (`standalone.css` tree-shaken out), real `404` on missing remote chunks, `/readyz` OK on all 3 SWS v3 containers, and failure isolation (`podman stop rivendell-forge_mf-inventory_1` → `502` on `/mf/inventory/*` while `/` and `/mf/workforce/*` stay `200`; `podman start` recovers `/mf/inventory/*` immediately with zero Host rebuild).

---

## 2026-12-20 — Slice 6 Complete (6.1–6.5): OpenTelemetry & Distributed Observability

### Summary of Changes
- **Architecture & Spec (`adr/`, `specs/`):**
  - Authored and accepted `adr/0012-opentelemetry-and-distributed-observability.md`, updated `adr/0004-local-infra-and-messaging-reliability.md` and `adr/README.md`, and authored & marked implemented `specs/006-opentelemetry-observability.md`.
- **Opt-In Local Observability Stack & Caddy Gateway (`infra/` — Slice 6.1):**
  - Added `otel-lgtm` (`docker.io/grafana/otel-lgtm:latest`, `--profile observability`, persistent `lgtm_data:/data`, loopback `:3000` Grafana UI, `:4317` OTLP/gRPC, `:4318` OTLP/HTTP) to `infra/compose.yml`.
  - Added opt-in Caddy tracing snippets (`infra/caddy/tracing.disabled.caddy` and `infra/caddy/tracing.enabled.caddy` exporting OTLP/HTTP to `http://otel-lgtm:4318` as `rivendell-forge-gateway`) and wired `infra/caddy/Caddyfile`, `infra/up.sh --observability`, `infra/down.sh`, `infra/.env.example`, and `infra/README.md`.
- **Polyglot Instrumentation & Verification (Slices 6.2–6.5):**
  - **6.2 `rivendell-forge-identity` (Go):** OTel v1.48.0 OTLP/HTTP traces & logs (`otelslog` + `MultiHandler`), HTTP tracing middleware, outbox migration `00003` + `sqlcgen`, NATS header injection, JSONL `trace_id`/`span_id` (**83.7%** stmts, max file 246 LOC).
  - **6.3 `rivendell-forge-smiths` (Rust):** OTel 0.33 + `tracing-opentelemetry 0.34` + `opentelemetry-appender-tracing` over pure-Rust `reqwest`/`rustls` (zero OpenSSL/`aws-lc-sys`/`tonic`), Axum & JWKS tracing, outbox migration `0003`, JetStream `CONSUMER` `child-of` span, JSONL `trace_id`/`span_id` (**69/69** tests, **81.04%** pure prod lines, max file 299 LOC).
  - **6.4 `rivendell-forge-materials` (Swift 6):** `swift-distributed-tracing 1.8.0` + `swift-otel 1.6.1` OTLP/HTTP traces & logs (`MultiplexLogHandler`), Hummingbird 2 & `grpc-swift-2` `:9093` tracing, JWKS injection, outbox migration `0002`, pure SwiftNIO NATS `HPUB` headers, JSONL `trace_id`/`span_id` (**51/51** tests, **84.81%** lines, max file 268 LOC).
- **Documentation Closeout:**
  - Updated `specs/006-opentelemetry-observability.md`, `roadmap.md`, and `retrospectives.md`.

### Verification
- Validated Caddy configs (`caddy validate` + `caddy adapt`) and audited cross-repo contract conformance (zero OTel/Tracing imports in `domain/`/`app/`).
- Passed all 3 Vault-free & LGTM-free ephemeral `make test-integration` suites sequentially (`identity`, `smiths` 2/2 in `0.64s`, `materials` in `0.431s`).
- Verified full-stack `./up.sh --observability` E2E in Grafana LGTM (`:3000`):
  - **Tempo:** Unified 5-span trace (`rivendell-forge-gateway` → `rivendell-forge-identity` → `rivendell-forge-smiths`) and 4-span trace (`rivendell-forge-gateway` → `rivendell-forge-materials`) with zero `/healthz`/`/readyz` or self-tracing spans.
  - **Loki:** Correlated OTLP logs from all 3 backend services matching both `trace_id`s, plus matching `trace_id`/`span_id` in `infra/logs/{identity,smiths,materials}-2026-12-20.log`.
  - **Persistence:** Restarted via `./up.sh --observability --no-build` and confirmed traces and logs persisted in `lgtm_data`.
- Verified default no-op mode (`./up.sh --no-build`): `otel-lgtm` not running (`:3000` unreachable), all healthchecks & gateway smoke requests green, JSONL logs omit `trace_id`/`span_id`, and zero OTLP errors in gateway or service logs.

---

## 2026-12-19 — Slice 5 Complete (5.2–5.5): Polyglot YAML Config, OpenBao Secrets & Full-Stack Verification

- Completed externalized YAML configuration (`config/default.yaml` baked at `/etc/forge/default.yaml` + `CONFIG_FILE` overlay → env vars → `*_FILE` secrets) and removed all hardcoded secret fallbacks across all 3 backend microservices:
  - **5.2 `rivendell-forge-identity` (Go):** Modular `internal/config/{schema,loader,env,validate}.go` (100% package coverage, 82.8% whole-repo) + `gopkg.in/yaml.v3` (`KnownFields(true)`).
  - **5.3 `rivendell-forge-smiths` (Rust):** Modular `src/config/{duration,schema,overlay,env,validate,mod}.rs` + `adapter/jwks/{mod,cache}.rs` SRP split (82.32% pure prod line coverage) + `serde_yaml_ng` (`deny_unknown_fields`).
  - **5.4 `rivendell-forge-materials` (Swift 6):** Modular `Sources/MaterialsCore/Config/{ConfigDuration,ConfigSchema,ConfigYAML,ConfigEnv,ConfigValidator,ConfigLoader}.swift` (83.58% whole-repo line coverage) + `Yams` with strict `Node` key-allowlist validation.
- **5.5 Full-Stack Verification:**
  - Verified clean `infra/up.sh --reset` full-stack boot (`openbao`, `openbao-init`, `postgres`, `nats`, `identity`, `smiths`, `materials`, `web`, `gateway`) with zero plaintext passwords in source or Compose.
  - Verified redacted startup config logs across all 3 services, `--healthcheck`, seeded materials (`6`), and E2E requests through Caddy gateway `:8080`.
  - Verified per-service `tmpfs` secret isolation (`0400`, UID `65532`; `smiths` and `materials` see only their own `db_password`).
  - Verified Ed25519 JWT signing key persistence across `infra/up.sh --no-build` restart: identical JWKS public key and pre-restart access token accepted (`200 OK`) across `/v1/auth/me`, `/v1/smiths`, and `/v1/materials`.
  - Verified all 3 `make test-integration` suites pass Vault-free against ephemeral `infra/compose.test.yml`.
- Updated `roadmap.md` (marked Slice 5 complete) and recorded Slice 5 learnings in `retrospectives.md`.

---

## 2026-12-19 — Investigation: Local Contract Mocking Options (Future Work / Icebox)

- Evaluated local mocking approaches to avoid booting and rebuilding the entire polyglot stack during focused single-service or UI development while preventing mock drift.
- Documented full comparison of **MSW**, **Stoplight Prism** (OpenAPI REST + validation proxy), **Bavix GripMock** (Go gRPC stubs from `.proto`), and **Microcks** (all-in-one OpenAPI/gRPC/AsyncAPI hub + contract testing) in `notes/local-mocking-options.md`.
- Logged as unscheduled future work in `roadmap.md` (Section 3 — Icebox), targeted for revisit around Slice 7 (`commissions` internal gRPC) or Slices 8/11 (UI / microfrontends).

---

## 2026-12-18 — Slice 5.1: OpenBao Secrets Vault & Compose YAML Overlays

### Summary of Changes
- **OpenBao server & one-shot bootstrap (`infra/openbao/`):**
  - Added `infra/openbao/config.hcl` using OpenBao 2.x integrated `storage "raft"` (`/openbao/file/data`), Web UI enabled on `127.0.0.1:8200`, and `disable_mlock = true`.
  - Added least-privilege HCL policies (`infra/openbao/policies/{postgres,identity,smiths,materials}.hcl`) and one-shot `bao agent` (`exit_after_auth = true`) rendering configs (`infra/openbao/agent/{postgres,identity,smiths,materials}.hcl`).
  - Added idempotent `infra/openbao/init.sh` that auto-initializes and unseals OpenBao (persisting local dev bootstrap keys in `openbao_data/.bootstrap` without logging secrets/tokens), enables KV v2 (`secret/`) and AppRole auth, seeds strong random DB passwords + an RFC 8410 Ed25519 PKCS#8 PEM JWT signing key + `bootstrap_steward_password`, renders per-service `0400` secret files into isolated RAM-backed `tmpfs` volumes, and aligns ownership (`70:70` for `postgres`, rootless UID `0` → `65532` for `keep-id` services).
- **Compose & Postgres init:**
  - Updated `infra/compose.yml` with `openbao`, `openbao-init`, named RAM-backed `tmpfs` secret volumes (`secrets_{postgres,identity,smiths,materials}` held `:ro` on `openbao` so Podman never unmounts them after `openbao-init` exits or during single-service restarts), `CONFIG_FILE` mounts, and `*_FILE` env vars with zero plaintext DB/steward passwords.
  - Added thin Compose YAML overlays (`infra/config/{identity,smiths,materials}.yaml`).
  - Updated `infra/postgres/init/01-init-schemas.sh` to read `*_DB_PASSWORD_FILE` with fallback to `*_DB_PASSWORD` env vars and safe `psql` `:"ident"` / `:'literal'` variable quoting.
- **Scripts & Docs:**
  - Added `infra/bao-token.sh` to print the dev OpenBao root token on demand.
  - Updated `infra/up.sh`, `infra/down.sh` (`--reset` removes `openbao_data` and `secrets_*` volumes), `infra/.env.example`, `infra/README.md`, and `adr/0011-config-and-secrets-vault.md`.

### Verification
- Syntax-checked all shell scripts (`sh -n` / `bash -n`) and parsed all YAML files.
- Verified clean `--reset` boot of `openbao` → `openbao-init` (exit `0`, zero leaked tokens/secrets in logs) → `postgres` (healthy, all 3 roles/schemas created via `*_FILE`).
- Verified `secrets_{identity,smiths,materials}` permissions (`0400`, `65532:65532` under `keep-id:uid=65532,gid=65532`), cross-service isolation, valid Ed25519 PKCS#8 PEM parsing (`openssl pkey -pubout`), least-privilege AppRole policy enforcement (`smiths` allowed `forge/smiths`, denied `forge/identity`), and PostgreSQL auth for all 3 service users with rendered `db_password` files.
- Verified persistence across `./down.sh` + restart without `--reset` (identical Ed25519 public key and DB auth).
- Verified `infra/compose.test.yml` via `infra/run-with-test-infra.sh` still initializes all 3 Postgres roles/schemas cleanly using env-var fallback.
