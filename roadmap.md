# Architecture Summary & Milestone Index

> Lightweight architecture decision index and slice map for **The Forge of Rivendell**.
> Live task checklists, wave progress, and icebox details live on **[GitHub Project — The Forge of Rivendell (#4)](https://github.com/users/rojoherrero/projects/4)** (all tickets centralized in `rivendell-forge-docs`).

> [!IMPORTANT]
> **Up Next:** [Slice 21 — Environment-Scoped Boot Modes & Selective Local Dev (#30)](https://github.com/rojoherrero/rivendell-forge-docs/issues/30) · **Completed:** Slices 0–11 · **Following:** [Slice 12 (`materials` in Rust, #4)](https://github.com/rojoherrero/rivendell-forge-docs/issues/4) · [Slice 13 (`identity` in Rust, #5)](https://github.com/rojoherrero/rivendell-forge-docs/issues/5) · [Slice 14 (Playwright Browser E2E, #6)](https://github.com/rojoherrero/rivendell-forge-docs/issues/6)

## 1. Summary of Locked Architecture Decisions

| Area | Decision | Reference |
| --- | --- | --- |
| **Repo topology** | Polyrepo (`rivendell-forge-docs` + 1 repo per service/MFE) | [ADR 0002](adr/0002-polyrepo-and-contracts.md) |
| **Backend languages** | **Go and Rust** — **Rust** for platform/perimeter & high-integrity ledgers (`gateway`, `smiths`, `materials` Slice 12, `identity` Slice 13, `treasury` Slice 17) and **Go** for workflows & external integrations (`commissions`, `procurement` Slice 19); Swift **frozen** | [ADR 0001](adr/0001-tech-stack-and-messaging.md), [ADR 0003](adr/0003-auth-and-workforce-boundary.md), [ADR 0008](adr/0008-internal-grpc-boundary.md), [ADR 0015](adr/0015-consolidate-backend-to-go-and-rust.md) |
| **Message broker** | NATS JetStream (non-JVM) | [ADR 0001](adr/0001-tech-stack-and-messaging.md) |
| **Async & RPC contracts** | Protobuf via Buf in `proto/` (local `buf generate`); REST/JSON + OpenAPI (`openapi/`) externally; shallow internal gRPC (`:9093`) | [ADR 0002](adr/0002-polyrepo-and-contracts.md), [ADR 0008](adr/0008-internal-grpc-boundary.md) |
| **Database & Infra** | Shared Compose in `infra/`; single Postgres with 1 schema + 1 DB role per service; ephemeral `tmpfs` `infra/compose.test.yml` for integration tests | [ADR 0004](adr/0004-local-infra-and-messaging-reliability.md) |
| **AuthN / AuthZ** | Ed25519 Access JWT + JWKS + DB-backed revocable Refresh Tokens + RBAC (`steward`, `master_smith`, `smith`, `patron`) | [ADR 0003](adr/0003-auth-and-workforce-boundary.md) |
| **Reliability** | JetStream durable acks + `processed_events` idempotency + Transactional Outbox (`outbox_events` + `FOR UPDATE SKIP LOCKED`) + `FORGE_DLQ` | [ADR 0004](adr/0004-local-infra-and-messaging-reliability.md) |
| **Observability** | Structured JSON logs (`infra/logs/<service>-YYYY-MM-DD.log`), `/healthz` & `/readyz`, `X-Request-Id` / `correlation_id`, opt-in OpenTelemetry OTLP/HTTP (`infra/up.sh --observability` → Grafana `otel-lgtm` `:3000`; silent no-op by default) | [ADR 0004](adr/0004-local-infra-and-messaging-reliability.md), [ADR 0012](adr/0012-opentelemetry-and-distributed-observability.md) |
| **Service internals** | Pragmatic Hexagonal (Ports & Adapters) + `UnitOfWork` port (Go closure / Rust `TxScope`) | [ADR 0005](adr/0005-service-internal-architecture.md) |
| **Go stack & tests** | Stdlib `net/http` + `log/slog`, `pgx/v5` + `sqlc`, embedded `goose`, unit fakes + Compose integration tests + `scripts/go-cover-html/` | [ADR 0006](adr/0006-go-service-stack-and-testing.md) |
| **Rust stack & tests** | `tokio` + `axum` + `tracing` (JSON), `sqlx` (`migrate!`, `rustls`), `async-nats` + `prost`, unit fakes + `#[ignore]` integration tests + `clippy -D warnings` | [ADR 0007](adr/0007-rust-service-stack-and-testing.md) |
| **Swift stack (frozen)** | **Frozen (maintenance-only)** for legacy `rivendell-forge-materials` pending Slice 12 Rust rewrite | [ADR 0010](adr/0010-swift-service-stack-and-testing.md) *(superseded)*, [ADR 0015](adr/0015-consolidate-backend-to-go-and-rust.md) |
| **Web UI & Gateway** | Unified Rust Edge Gateway & Lean Token-Handler BFF (`rivendell-forge-gateway` `:8080`, AEAD `HttpOnly` cookies, JWKS AuthN, CSRF, rate limiting) + React 19/TS MFEs (`rivendell-forge-web` Host + `mf-inventory`, `mf-workforce`; frozen Go+WASM `mf-commerce` rewritten in Slice 15) on rootless Rust `static-web-server` v3 | [ADR 0009](adr/0009-web-ui-and-gateway-baseline.md), [ADR 0013](adr/0013-microfrontends-architecture.md), [ADR 0014](adr/0014-edge-gateway-and-lean-bff.md), [ADR 0016](adr/0016-standardize-mfes-on-react-retire-wasm-crud.md) |
| **Config & Secrets** | Per-service `config/default.yaml` + `CONFIG_FILE` overlay → env vars → `*_FILE` secrets; environment-scoped Compose boot modes (`./up.sh` local deterministic dev + `.local-secrets/` vs `./up.sh --prod` **OpenBao** + one-shot `bao agent` + isolated `tmpfs` volumes) | [ADR 0011](adr/0011-config-and-secrets-vault.md), [ADR 0017](adr/0017-environment-scoped-boot-modes.md) |
| **AI & Delivery Workflow** | Spec-driven (`AGENTS.md`, `specs/`, `adr/`, contracts, `CHANGELOG.md`, `retrospectives.md`) + [GitHub Project #4](https://github.com/users/rojoherrero/projects/4) + isolated worktrees & PRs (`scripts/worktree.sh`) | [AGENTS.md](AGENTS.md) |

## 2. Vertical Slices & Milestones

| Slice | Milestone | Status | Specs / Tracking |
| --- | --- | --- | --- |
| **0** | Architecture, Contracts & Local Infra | Complete | [ADR 0001–0004](adr/README.md), [retrospectives.md](retrospectives.md) |
| **1** | `rivendell-forge-identity` (Go) | Complete | [Spec 001](specs/001-identity-service.md) |
| **2** | `rivendell-forge-smiths` (Rust) | Complete | [Spec 002](specs/002-smiths-service.md) |
| **2.5** | Reliability & Test Hardening (Transactional Outbox + `FORGE_DLQ`) | Complete | [ADR 0004](adr/0004-local-infra-and-messaging-reliability.md) |
| **3** | Forge UI, Gateway & `rivendell-forge-materials` (Swift 6 + gRPC) | Complete | [Spec 003](specs/003-gateway-and-web-ui.md), [Spec 004](specs/004-materials-service.md) |
| **4** | Refactoring, SOLID Quality, `make coverage` & Ephemeral `compose.test.yml` | Complete | [retrospectives.md](retrospectives.md) |
| **5** | Externalized YAML Configuration & OpenBao Secrets Vault | Complete | [ADR 0011](adr/0011-config-and-secrets-vault.md), [CHANGELOG.md](CHANGELOG.md) |
| **6** | OpenTelemetry & Distributed Observability (Grafana `otel-lgtm`) | Complete | [ADR 0012](adr/0012-opentelemetry-and-distributed-observability.md), [Spec 006](specs/006-opentelemetry-observability.md) |
| **7** | Microfrontends Evolution (`rivendell-forge-web`, `mf-inventory`, `mf-workforce`, SWS v3) | Complete | [ADR 0013](adr/0013-microfrontends-architecture.md), [Spec 007](specs/007-microfrontends.md) |
| **8** | Commissions Service (`commissions` Go + `mf-commerce` Go/WASM) | Complete | [Spec 008](specs/008-commissions-service.md), [CHANGELOG.md](CHANGELOG.md) |
| **9** | Unified Rust Edge Gateway & Lean BFF (`rivendell-forge-gateway`) | Complete | [ADR 0014](adr/0014-edge-gateway-and-lean-bff.md), [Spec 009](specs/009-edge-gateway-bff.md) |
| **10** | General Review, Hardening, Readable Go Coverage & UI/UX Consistency | Complete | [ADR 0015](adr/0015-consolidate-backend-to-go-and-rust.md), [ADR 0016](adr/0016-standardize-mfes-on-react-retire-wasm-crud.md), [CHANGELOG.md](CHANGELOG.md) |
| **11** | Polyglot Mutation Testing (`cargo-mutants`, `gremlins`, `StrykerJS`) | Complete | [Epic #1](https://github.com/rojoherrero/rivendell-forge-docs/issues/1), [CHANGELOG.md](CHANGELOG.md), [retrospectives.md](retrospectives.md) |
| **21** | Environment-Scoped Boot Modes (`--local` / `--prod`) & Selective Local Dev | **In Progress** | [Epic #30](https://github.com/rojoherrero/rivendell-forge-docs/issues/30), [ADR 0017](adr/0017-environment-scoped-boot-modes.md), [Spec 010](specs/010-environment-boot-modes.md) |
| **12** | Rewrite `rivendell-forge-materials` in Rust (Retire Swift) | Planned | [Epic #4](https://github.com/rojoherrero/rivendell-forge-docs/issues/4) |
| **13** | Rewrite `rivendell-forge-identity` in Rust (Rust Platform/Infra Plane) | Planned | [Epic #5](https://github.com/rojoherrero/rivendell-forge-docs/issues/5) |
| **14** | Playwright Browser E2E Suite & Full Frontend Audit / Refactor | Planned | [Epic #6](https://github.com/rojoherrero/rivendell-forge-docs/issues/6) |
| **15** | Rewrite `rivendell-forge-mf-commerce` in React 19 / TS (Retire Go + WASM CRUD) | Planned | [Epic #7](https://github.com/rojoherrero/rivendell-forge-docs/issues/7) |
| **16** | Patron Self-Registration, Marketing Landing Page & Customer Portal (`rivendell-forge-portal`) | Planned | [Epic #8](https://github.com/rojoherrero/rivendell-forge-docs/issues/8) |
| **17** | Treasury / Billing Service (`treasury`, Rust) & Client-Side Rust+WASM PDF Invoices | Planned | [Epic #9](https://github.com/rojoherrero/rivendell-forge-docs/issues/9) |
| **18** | Native Android App (`rivendell-forge-android`, Kotlin + Compose + PITest) | Planned | [Epic #10](https://github.com/rojoherrero/rivendell-forge-docs/issues/10) |
| **19** | Procurement / Suppliers Service (`procurement`, Go) | Planned | [Epic #11](https://github.com/rojoherrero/rivendell-forge-docs/issues/11) |
| **20** | AI Inside the Forge (`lorekeeper`, `pgvector` + LLM) | Planned | [Epic #12](https://github.com/rojoherrero/rivendell-forge-docs/issues/12) |

## 3. Icebox

| Idea | Notes / Ticket |
| --- | --- |
| Automated Code Quality Gates ($0 Linters / SonarCloud / CI) | [Issue #13](https://github.com/rojoherrero/rivendell-forge-docs/issues/13) |
| Local Contract Mocking & Lightweight Dev Loops (MSW / GripMock / Prism / Microcks) | [Issue #14](https://github.com/rojoherrero/rivendell-forge-docs/issues/14), [notes/local-mocking-options.md](notes/local-mocking-options.md) |
