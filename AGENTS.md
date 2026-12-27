# AI Engineering Playbook (`AGENTS.md`)

This file defines shared conventions for humans and AI agents working across **The Forge of Rivendell** repositories (`rivendell-forge-docs` and every service repo).

## 1. Source of Truth Hierarchy

Before designing or coding in any service repository, consult `rivendell-forge-docs` in this order:
1. **`adr/`** — Accepted architectural decisions (do not contradict without proposing a superseding ADR).
2. **`vision.md`** — Timeless domain vision: ubiquitous language, RBAC roles, and domain bounded contexts only (keep slice numbers, tech stacks, and platform/refactoring milestones out of `vision.md` — those live in `roadmap.md`).
3. **`proto/`**, **`openapi/`**, & **`contracts/mfe/`** — Authoritative async event & internal gRPC schemas (Protobuf/Buf), HTTP contracts (OpenAPI), and Staff Console MFE SDK/theme contracts (`contracts/mfe/`).
4. **`specs/`** — **Work done:** living canonical specifications of the implemented system (scope, contracts, edge cases, acceptance criteria). Keep these updated as each slice completes.
5. **`roadmap.md`**, **`notes/`**, **`CHANGELOG.md`**, & **`retrospectives.md`** — **Architecture summary, reference notes & cross-repo logs:** lightweight architecture decision summary & milestone index (`roadmap.md` — linking slices and icebox items to GitHub Issues without duplicating task checklists), durable reference notes & research (`notes/`), cross-repo changelog (`CHANGELOG.md`), and post-slice learnings (`retrospectives.md`).
6. **GitHub Project Board ([The Forge of Rivendell #4](https://github.com/users/rojoherrero/projects/4)) — Live Execution Tracking:** Architectural truth stays in Git (items 1–5 above); live cross-repo execution uses GitHub Projects v2 (`gh project` / `gh issue` / `gh api`, requiring `gh` `project` + `repo` scopes). All tickets (Slice **Epics** and Wave **Sub-issues**) are centralized in **`rivendell-forge-docs`** so GitHub automatically assigns a single monotonic ticket number (`#1`, `#2`, `#3`, ...) across the entire platform, tagged with `Target Repo`, `Status` (`Backlog` → `Ready` → `In Progress` → `In Review` → `Done`), `Slice`, `Area`, and `Priority` on Project `#4`.

## 2. Spec-Driven Slice Workflow

Every feature or microservice slice follows five steps:

1. **Spec:** Write a concise slice spec in `specs/` (goals, non-goals, HTTP endpoints, NATS events, failure modes, acceptance criteria).
2. **Contracts:** Define or update `.proto` event schemas (linted with `buf lint`) and OpenAPI specs in `rivendell-forge-docs`.
3. **Plan & Track:** Create and link wave GitHub Sub-issues inside `rivendell-forge-docs` (tagged with `Target Repo` on Project `#4`) under the slice's parent Epic — avoiding duplicate cross-repo checklists in Git. Inside each service/MFE repo worktree, use a temporary, gitignored `plan/` checklist only when a single ticket is large enough to benefit from local step tracking, and remove it before opening the PR.
4. **Implement & Verify:** Write code alongside unit + integration tests (real Postgres & NATS via Compose where appropriate). Never skip error handling, idempotency checks, or migrations. Update Sub-issue `Status` (`In Progress` → `In Review` → `Done`) as waves finish.
5. **Close & Retrospect:** Fold the completed work into `specs/` (work done), update the slice status row and top active-slice banner in `roadmap.md`, close the Slice Epic (and move it to `Done` on Project `#4`), remove any remaining temporary plans, record completed milestones/slices in each modified service/MFE repo's root `CHANGELOG.md` and in `rivendell-forge-docs/CHANGELOG.md`, and record key pitfalls/learnings in `retrospectives.md`.

### Git Worktrees, Branches & PR Workflow

All ticket work runs in isolated git worktrees and feature branches — keep every primary `rivendell-forge-*` checkout clean on `main`:

- **Worktree location:** `<workspace>/.worktrees/<short-repo>-<issue>` (e.g., `.worktrees/commissions-17`, `.worktrees/docs-3`), paired with a `.worktrees/rivendell-forge-docs -> ../rivendell-forge-docs` symlink so service/MFE Makefiles (`../rivendell-forge-docs/...`) work unmodified. Use `rivendell-forge-docs/scripts/worktree.sh` (`add` / `remove` / `list`) to manage worktrees consistently.
- **Branch naming:** `<type>/<issue>-<slug>` where `<issue>` is the centralized `rivendell-forge-docs` ticket number and `<type>` is one of `feat`, `fix`, `chore`, `refactor`, `docs`, `test`, `ci`, `perf`, `build` (e.g., `chore/17-gremlins-mutants`, `feat/4-materials-rust`, `docs/3-slice-11-closeout`).
- **Always PR lifecycle:**
  1. **Start:** Move the ticket to `In Progress` on Project `#4` and create its worktree + branch from up-to-date `main` (`rivendell-forge-docs/scripts/worktree.sh add <repo> <issue> <type>/<issue>-<slug>`).
  2. **Implement & Verify:** Run builds, unit/integration tests, coverage, and mutation checks inside the worktree.
  3. **Review & Open PR:** After user approval to commit & push, push the branch and open a GitHub PR targeting `main` with `Closes rojoherrero/rivendell-forge-docs#<issue>` (or `Closes #<issue>` inside `rivendell-forge-docs`) in the PR body, then move the ticket to `In Review` on Project `#4`.
  4. **After Merge:** Fast-forward `main` in the primary checkout (`git pull --ff-only`), remove the worktree and local merged branch (`worktree.sh remove <repo> <issue> --delete-branch`), and verify the ticket is closed and marked `Done` on Project `#4`.

## 3. Cross-Service Engineering Rules

- **Internal architecture:** Follow Pragmatic Hexagonal Architecture (Ports & Adapters) with a `UnitOfWork` port for atomic multi-repository transactions (see [ADR 0005](adr/0005-service-internal-architecture.md)). Keep `domain/` and `app/` free of HTTP, SQL driver, NATS, and Protobuf imports.
- **Backend stack policy (Go + Rust):** Consolidate all backend services on **Go** and **Rust** per [ADR 0015](adr/0015-consolidate-backend-to-go-and-rust.md) (Rust for platform/security perimeter & high-integrity ledgers; Go for workflows, orchestration & external integrations).
- **Go baseline & testing:** Use stdlib `net/http` + `log/slog`, `pgx/v5` + `sqlc`, embedded `goose` migrations, fast unit tests with hand-written in-memory fakes, `//go:build integration` tests against the ephemeral RAM-backed `infra/compose.test.yml` stack (via `infra/run-with-test-infra.sh`), and `scripts/go-cover-html/` for readable `coverage/index.html` reports (`make coverage`) (see [ADR 0006](adr/0006-go-service-stack-and-testing.md)).
- **Rust baseline & testing:** Use `tokio` + `axum` + `tower-http` + `tracing` (JSON), `sqlx` (runtime queries + embedded `sqlx::migrate!`, `rustls`), `async-nats` + `prost` (`buf generate`), `thiserror`, fast `cargo test` unit fakes + `#[ignore]` integration tests against `infra/compose.test.yml`, and `cargo clippy --all-targets -- -D warnings` + `cargo fmt --check` (see [ADR 0007](adr/0007-rust-service-stack-and-testing.md)).
- **Swift baseline (frozen — legacy only):** Swift is **frozen** per [ADR 0015](adr/0015-consolidate-backend-to-go-and-rust.md) — do not start new services or modules in Swift. `rivendell-forge-materials` remains maintenance-only under its existing [ADR 0010](adr/0010-swift-service-stack-and-testing.md) baseline (`Hummingbird 2` + `grpc-swift-2` + `postgres-nio`) until rewritten in Rust (Slice 12 in `roadmap.md`).
- **Frontend / MFE baseline (React 19 / TypeScript):** Standardize Staff Console Host & Microfrontend remotes on **React 19 / TypeScript** (`@module-federation/vite`, `openapi-typescript`, Tailwind CSS v4, rootless Rust `static-web-server` v3) consuming synced `contracts/mfe/` SDK/theme contracts per [ADR 0013](adr/0013-microfrontends-architecture.md) and [ADR 0016](adr/0016-standardize-mfes-on-react-retire-wasm-crud.md). Go+WASM `rivendell-forge-mf-commerce` is frozen (maintenance-only) pending its Slice 15 React rewrite; reserve future WASM strictly for focused compute modules.
- **Database isolation:** Each service owns a single PostgreSQL schema and dedicated DB role (e.g., `identity`, `smiths`). Never query another service's schema directly.
- **Event & RPC contracts:** All NATS JetStream messages (`proto/forge/<domain>/v1/events.proto`) and internal synchronous gRPC services (`proto/forge/<domain>/v1/service.proto`, reserved for immediate service-to-service RPC per [ADR 0008](adr/0008-internal-grpc-boundary.md)) are serialized with **Protobuf** generated from `rivendell-forge-docs/proto/` via `buf generate`. Never hand-write divergent payload structs. Keep internal gRPC hops shallow (1 hop + deadlines), keep `domain/`/`app/` gRPC-free, and propagate Bearer JWT + `x-request-id` metadata.
- **Idempotency:** Every event consumer persists processed `event_id` values inside its own Postgres schema transactionally with its state update.
- **AuthN/AuthZ:** Only `identity` handles passwords and signs JWTs (Ed25519). Other services verify JWTs statelessly via `identity`'s `/.well-known/jwks.json` endpoint and enforce RBAC claims.
- **Operational baseline:** Every service exposes `/healthz` (liveness), `/readyz` (DB + NATS readiness), and structured JSON logs.
- **Minimum test coverage:** Every active repository must maintain at least **85%** whole-repo test coverage (`make coverage`).
- **Polyglot mutation testing:** Every active repository (and every rewrite/new service starting Slice 12+) exposes opt-in `make mutants` and `make mutants-diff` targets enforcing a uniform **≥ 85%** mutation score on high-leverage domain invariants, state machines, auth/security adapters, config validation, and stateful UI logic (excluding `main.*`, generated stubs, DB/OTel wiring glue, and pure presentational JSX):
  - **Rust:** `cargo-mutants` (`.cargo/mutants.toml`, `--min-score 85` gate via `scripts/update-mutation-badge.sh`, `--in-diff` for diff runs).
  - **Go:** `gremlins` (`.gremlins.yaml` with `threshold.efficacy: 85`, `--diff` + `--fail-on timed-out,errored,flaky` for diff runs).
  - **TypeScript / React:** containerized `StrykerJS` (`@stryker-mutator/core` + `@stryker-mutator/vitest-runner`, `concurrency: 4`, shared `contracts/mfe/stryker-jsx-ignorer.mjs` synced via `make gen-contracts`, `thresholds.break: 85`, `--incremental` for diff runs).
  - **Future Android (Slice 18):** JVM **PITest** via `gradle-pitest-plugin`.
- **Slim OCI containers (Podman/Buildah):** Every service uses a multi-stage `Containerfile` producing a minimal, non-root image (`scratch` or `distroless/static:nonroot`, no shell/package manager):
  - **Go:** Static binary (`CGO_ENABLED=0`, `-trimpath -ldflags="-s -w"`).
  - **Rust:** Static `musl` binary with pure-Rust TLS (`rustls`, no OpenSSL) and stripped release symbols.
  - Because `scratch`/`distroless` has no `curl`/`sh`, provide a lightweight self-check flag (e.g., `--healthcheck`) when container healthchecks are needed.
- **Build little by little:** Avoid speculative abstractions or unplanned infrastructure (e.g., no Kubernetes, service mesh, or external session stores until their designated slice).
