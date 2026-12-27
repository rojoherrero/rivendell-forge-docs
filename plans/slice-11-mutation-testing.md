# Slice 11 — Polyglot Mutation Testing Plan & Wave Breakdown

> **Status:** In Progress (Waves 0–1 Complete — Ready for Wave 2)
> **Scope:** 6 active repositories (`gateway`, `smiths`, `commissions`, `web`, `mf-inventory`, `mf-workforce`) + shared tooling & docs in `rivendell-forge-docs`.
> **Excluded:** `rivendell-forge-identity` (on hold pending Slice 13 Rust rewrite → `cargo-mutants` in Slice 13), `rivendell-forge-materials` (frozen Swift 6 per ADR 0015 → `cargo-mutants` in Slice 12), and `rivendell-forge-mf-commerce` (frozen Go+WASM per ADR 0016 → `StrykerJS` in Slice 15).

---

## 1. Locked Decisions

| Dimension | Locked Decision |
| --- | --- |
| **Rust Tooling** | Host-native `cargo-mutants` (`27.1.0` already installed) configured via `.cargo/mutants.toml`. |
| **Go Tooling** | Host-native `gremlins` (pinned `go install` into `~/go/bin`, verified against Go `1.27.5`) configured via `.gremlins.yaml`. |
| **TS / React Tooling** | Containerized `StrykerJS` (`@stryker-mutator/core` + `@stryker-mutator/vitest-runner`) invoked via existing `$(NODE_RUN)` (`node:22-alpine`) in each repo's `Makefile` + `stryker.config.mjs`. |
| **Uniform Pass Bar** | **All languages (Rust, Go, TS/React): `≥ 85%` mutation score** on the scoped modules (~85%+ target — kill high-signal survivors without chasing brittle 100% or bloated ignore lists). **Rust (`cargo-mutants`):** exits `2` on any missed mutant, so `make mutants` delegates the `≥ 85%` gate to `update-mutation-badge.sh --min-score 85` (still failing immediately on baseline/build errors, exit ≠ `0`/`2`). **Go (`gremlins`):** `threshold.efficacy: 85`. **TS/React (`StrykerJS`):** `thresholds: { high: 90, low: 85, break: 85 }`. |
| **TS/React `.tsx` Noise Strategy** | Mutate stateful `.tsx` logic directly (no pre-Slice-14 refactoring) using a lightweight shared JSX UI-attribute ignorer (suppressing `className`, `title`, `placeholder`, `aria-*`, SVG path attributes) while keeping `StringLiteral` **enabled** for RBAC roles, HTTP methods, CSRF headers, API paths, and error handling. |
| **Makefile Targets** | Every active repo exposes opt-in `make mutants` (full scoped run + report + badge update) and `make mutants-diff` (fast incremental/diff check: `cargo mutants --in-diff`, `gremlins unleash --diff`, `stryker run --incremental`). |
| **Badges & Reports** | Add shared `rivendell-forge-docs/scripts/update-mutation-badge.sh` (`--from-cargo-mutants`, `--from-gremlins`, `--from-stryker`; `>=85% brightgreen`, `>=70% yellow`, `<70% red`), add `![Mutation]` badges to active repo READMEs, and add a **Mutation** column to the polyrepo table in `rivendell-forge-docs/README.md`. Keep generated mutation output dirs gitignored & containerignored. |
| **Documentation Weight** | Lightweight — no new ADR 0017. Update `rivendell-forge-docs/AGENTS.md`, hub & sibling `README.md`s, `roadmap.md`, `retrospectives.md`, and hub + per-repo `CHANGELOG.md`. |

---

## 2. Target Scopes by Repository

> Focus strictly on high-leverage domain invariants, state machines, auth/security boundaries, validation, and stateful UI logic — excluding `main.*`, `sqlcgen/`, `gen/proto/`, DB/HTTP/OTel/logging wiring glue, and pure presentational JSX components.

| Wave | Repository | Tool | Scoped Files / Packages | Explicitly Excluded |
| --- | --- | --- | --- | --- |
| **Wave 1** | `rivendell-forge-gateway` | `cargo-mutants` | `src/domain/{model,policy,errors}.rs`, `src/app/{bff_service,session_manager}.rs`, `src/adapter/{crypto,ratelimit,jwks}/**/*.rs`, `src/adapter/http/cookie.rs`, `src/config/validate.rs` | `src/main.rs`, `src/logging.rs`, `src/observability/**`, `src/adapter/{identity,proxy}/**`, `src/adapter/http/{router,handlers,middleware,error}.rs`, `**/tests*.rs` |
| **Wave 1** | `rivendell-forge-smiths` | `cargo-mutants` | `src/domain/{model,events,errors}.rs`, `src/app/{smith_service,identity_sync}/mod.rs`, `src/adapter/jwks/**/*.rs`, `src/adapter/http/auth.rs`, `src/adapter/nats/consumer/processor.rs`, `src/config/validate.rs` | `src/main.rs`, `src/gen/**`, `src/logging.rs`, `src/observability/**`, `src/adapter/postgres/**`, `src/adapter/nats/{publisher,dlq,codec,consumer/jetstream}.rs`, `src/adapter/http/{router,handlers,dto,error,tracing_mw}.rs`, `**/tests*.rs` |
| **Wave 2** | `rivendell-forge-commissions` | `gremlins` | `./internal/domain/...`, `./internal/app/...`, `./internal/adapter/auth/...`, `./internal/config/...` *(verify `validate.go` noise vs signal)* | `cmd/`, `internal/gen/`, `internal/adapter/{postgres,http,nats,materialsgrpc}/`, `internal/observability/`, `internal/integration/` |
| **Wave 3** | `rivendell-forge-web` | `StrykerJS` | `src/api/{client,bff}.ts`, `src/auth/AuthContext.tsx`, `src/components/{RemoteRoute,RemoteErrorBoundary,ImperativeRemoteMount,ServiceHealthPill,ModalShell,ToastContext}.tsx`, `src/App.tsx` | `src/main.tsx`, `src/contracts/**`, `src/api/gen/**`, `src/shell/**`, `src/components/{Badges,Layout,ImperativeRemoteRoute}.tsx`, `src/pages/LoginPage.tsx`, `src/test/**`, `*.test.*` |
| **Wave 3** | `rivendell-forge-mf-inventory` | `StrykerJS` | `src/pages/MaterialsPage.tsx`, `src/features/materials/{CreateMaterialModal,StockAdjustmentPanel,MaterialDetailModal}.tsx` | `src/dev/**`, `src/contracts/**`, `src/api/gen/**`, `src/api/materialsClient.ts`, `src/features/materials/{constants,MaterialCard,MaterialFilters,ReservationsTable}.tsx`, `src/test/**`, `*.test.*` |
| **Wave 3** | `rivendell-forge-mf-workforce` | `StrykerJS` | `src/pages/{IdentitiesPage,SmithsPage,WorkbenchPage}.tsx`, `src/features/identities/{CreateIdentityModal,EditRolesModal,DeactivateIdentityModal}.tsx`, `src/features/smiths/{SmithDetailModal,SmithProfileForm,SmithAvailabilityPanel}.tsx` | `src/dev/**`, `src/contracts/**`, `src/api/gen/**`, `src/api/workforceClients.ts`, `src/features/identities/IdentityTable.tsx`, `src/features/smiths/{SmithBadges,SmithCard,SmithFilters}.tsx`, `src/test/**`, `*.test.*` |

---

## 3. Execution Waves

### Wave 0 — Shared Automation & Host Toolchain (`rivendell-forge-docs` + host `gremlins`) *(Complete)*
**Goal:** Establish shared badge automation, shared StrykerJS JSX ignorer contract, and verified Go `gremlins` binary before fanning out into language waves.
- [x] Create `rivendell-forge-docs/scripts/update-mutation-badge.sh` mirroring `update-coverage-badge.sh`:
  - `--from-cargo-mutants <outcomes.json>`: computes `caught / (caught + missed) * 100` (excluding `unviable`; reporting any `timeout` outcomes transparently).
  - `--from-gremlins <report.json>`: computes efficacy `killed / (killed + lived) * 100` from gremlins JSON output.
  - `--from-stryker <mutation.json>`: computes Stryker mutation score `(killed + timeout) / (killed + timeout + survived + noCoverage) * 100`.
  - Optional `--min-score <PCT>` flag (e.g., `85`): exits non-zero if computed score `< PCT` (used by Rust `make mutants` so `cargo-mutants`'s exit code `2` enforces the same `≥ 85%` bar as `gremlins` and `StrykerJS`).
  - Updates `![Mutation](https://img.shields.io/badge/mutation-<PCT>%25-<COLOR>)` (`>=85.0 brightgreen`, `>=70.0 yellow`, `<70.0 red`).
  - Verify with a lightweight shell test (`scripts/test-update-mutation-badge.sh`) against fixture JSON inputs for all 3 formats (including pass/fail `--min-score 85` checks).
- [x] Design & publish a tiny reusable StrykerJS JSX UI-attribute ignorer (`rivendell-forge-docs/contracts/mfe/stryker-jsx-ignorer.mjs`, synced via `make gen-contracts`) that ignores `JSXAttribute` string/template literals for purely visual attributes (`className`, `style`, `placeholder`, `title`, `viewBox`, `d`, `fill`, `stroke`, `strokeWidth`, `aria-hidden`, `data-testid`) without disabling `StringLiteral` globally.
- [x] Install pinned `gremlins` (`v0.10.2`) into `~/go/bin` via `go install` and verify it runs cleanly on Go `1.27.5` against `rivendell-forge-commissions/internal/domain` (`31/32` killed, `96.88%` efficacy in `1.15s`).

---

### Wave 1 — Rust Backends in Parallel (`rivendell-forge-gateway` + `rivendell-forge-smiths`) *(Complete)*
**Execution:** 2 parallel subagents (disjoint repos; concrete per-repo plans saved in `<repo>/plan/slice-11-plan.md`).
- [x] Add `.cargo/mutants.toml` in each repo scoping to the high-leverage files in Section 2, setting `output` to `mutants/`, and documenting any genuine equivalent/tracing/display exclusions (zero `exclude_re` needed in both repos!).
- [x] Add `make mutants` (runs `cargo mutants`, tolerates exit code `2` [missed mutants] while failing on any other non-zero exit code, then invokes `update-mutation-badge.sh --from-cargo-mutants mutants/mutants.out/outcomes.json --min-score 85`) and `make mutants-diff` (`git diff HEAD` → `cargo mutants --in-diff`) to each `Makefile`.
- [x] Add `mutants/` and `mutants.out/` (plus hardened Boy Scout context exclusions including `.cargo`, `tests`, docs/dotfiles) to `.gitignore` and `.containerignore`.
- [x] Run baseline `make mutants`, inspect surviving mutants, add targeted unit tests to kill high-signal survivors (and eliminate infinite-loop timeout patterns in `smiths/src/config/duration.rs`): `gateway` **79.9% → 95.9%** (`189/197` caught, 0 timeouts, coverage **87.7% → 90.0%**), `smiths` **97.0% → 100.0%** (`188/188` caught, 0 timeouts, coverage **87.1%**).
- [x] **Exit Gate (both repos):** `make fmt`, `make lint`, `make test`, `make coverage` (≥ 85%), `make mutants` (**≥ 85% score, 0 timeouts**, exit `0`), `make mutants-diff` smoke check, `make test-integration` (`smiths` 2/2 in 0.63s), `make build-image` (both `gateway:local` & `smiths:local` green), README mutation badges updated, `<repo>/CHANGELOG.md` updated.

---

### Wave 2 — Go Backend (`rivendell-forge-commissions`)
**Execution:** Focused single-repo wave (concrete plan in `rivendell-forge-commissions/plan/slice-11-plan.md`).
- [ ] Add `.gremlins.yaml` with `threshold.efficacy: 85`, JSON output (`mutants/gremlins-report.json`), and clean mutator settings.
- [ ] Add `make mutants` (checks `gremlins` availability with clear `go install` hint, runs scoped packages `./internal/domain/... ./internal/app/... ./internal/adapter/auth/...`, invokes `update-mutation-badge.sh --from-gremlins`) and `make mutants-diff` (`gremlins unleash --diff origin/main` / configurable `DIFF_BASE ?= HEAD~1`) to `Makefile`.
- [ ] Add `mutants/` to `.gitignore` and `.containerignore`.
- [ ] Run baseline `make mutants`, analyze surviving mutants (state machine transitions, boundary checks, compensating release, RBAC/JWKS guards, config validation), add targeted unit tests to kill meaningful survivors, and hit **≥ 85% efficacy**.
- [ ] **Exit Gate:** `make vet`, `make test`, `make coverage` (≥ 85%), `make mutants` (≥ 85% efficacy, exit `0`), `make mutants-diff` smoke check, `make test-integration`, `make build-image`, README mutation badge updated, `CHANGELOG.md` updated.

---

### Wave 3 — TypeScript / React Frontends in Parallel (`rivendell-forge-web`, `rivendell-forge-mf-inventory`, `rivendell-forge-mf-workforce`)
**Execution:** 3 parallel subagents (disjoint repos; concrete per-repo plans in `<repo>/plan/slice-11-plan.md`).
- [ ] Add `@stryker-mutator/core` and `@stryker-mutator/vitest-runner` to `devDependencies` (pinned compatible versions with Vitest `3.0.7` inside `node:22-alpine`) and update `package-lock.json`.
- [ ] Sync `stryker-jsx-ignorer.mjs` via `make gen-contracts` and add `stryker.config.mjs` (`testRunner: "vitest"`, `coverageAnalysis: "perTest"`, `vitest: { related: true }`, `reporters: ["html", "json", "clear-text", "progress"]`, `jsonReporter: { fileName: "reports/mutation/mutation.json" }`, `htmlReporter: { fileName: "reports/mutation/index.html" }`, `thresholds: { high: 90, low: 85, break: 85 }`).
- [ ] Add `make mutants` (`$(NODE_RUN) npm run mutants` + `update-mutation-badge.sh --from-stryker reports/mutation/mutation.json`) and `make mutants-diff` (`$(NODE_RUN) npm run mutants:diff` using `--incremental`) to each `Makefile` & `package.json`.
- [ ] Add `reports/` and `.stryker-tmp/` to `.gitignore` and `.containerignore`.
- [ ] Run baseline `make mutants`, kill meaningful surviving mutants with focused Vitest tests across auth/BFF/CSRF/routing/recovery (`web`) and validation/RBAC/query/modal logic (`mf-inventory`, `mf-workforce`) to surpass **≥ 85% mutation score** (`thresholds.break = 85`).
- [ ] **Exit Gate (all 3 repos):** `make gen-contracts`, `make typecheck`, `make lint`, `make test`, `make coverage` (≥ 95%), `make mutants` (≥ 85%, exit `0`), `make mutants-diff` smoke check, `make build`, `make build-image`, README mutation badge updated, `<repo>/CHANGELOG.md` updated.

---

### Wave 4 — Hub Docs, Badges, Roadmap & Retrospective (`rivendell-forge-docs` + Sibling READMEs)
**Execution:** Consolidate after Waves 1–3 pass all gates.
- [ ] Update `rivendell-forge-docs/README.md`: add **Mutation** column to the polyrepo table with synced badges for all 6 active repos and clear placeholders (`— (Slice 12/13/15)`) for frozen/on-hold repos; list `scripts/update-mutation-badge.sh` in the repo tree.
- [ ] Update `rivendell-forge-docs/AGENTS.md`: document the polyglot mutation testing standard (`make mutants` / `make mutants-diff`, uniform ≥ 85% mutation score floor across Rust, Go, TS/React, and future JVM PITest, and expectations for Slice 12/13/15 rewrites).
- [ ] Update sibling repo `README.md` quality-gates sections (`make mutants`, `make mutants-diff`, badge line) and `contracts/mfe/README.md` (`stryker-jsx-ignorer.mjs`).
- [ ] Update `rivendell-forge-docs/roadmap.md`: check off Slice 11 (noting `identity` deferred to Slice 13 Rust rewrite), advance `#active-slice` to **Slice 12 — Rewrite `rivendell-forge-materials` in Rust**.
- [ ] Append Slice 11 learnings (tool quirks, real bugs/weak assertions caught by mutants, execution times) to `rivendell-forge-docs/retrospectives.md` and record completion in `rivendell-forge-docs/CHANGELOG.md`.
- [ ] Present final summary of all pending changes across repos for user review & approval before removing completed `plans/slice-11-*.md` and `<repo>/plan/slice-11-*.md` plans and committing/pushing.
