# The Forge of Rivendell — Architecture, Contracts & Specs

![Polyglot](https://img.shields.io/badge/stack-Go%20%C2%B7%20Rust%20%C2%B7%20Swift%206%20%C2%B7%20TS%20%C2%B7%20WASM-00ADD8) ![Messaging](https://img.shields.io/badge/messaging-NATS%20JetStream-27AAE1?logo=natsdotio&logoColor=white) ![Secrets](https://img.shields.io/badge/secrets-OpenBao-2C4F7C) ![Observability](https://img.shields.io/badge/observability-OpenTelemetry-425CC7?logo=opentelemetry&logoColor=white) ![License](https://img.shields.io/badge/license-MIT-blue)

Central documentation, contracts, and local-infrastructure hub for **The Forge of Rivendell**, a polyglot microservices & microfrontends platform (**Go**, **Rust**, **Swift 6**, **React/TypeScript**, **WebAssembly**, **PostgreSQL 17**, **NATS JetStream**, **OpenBao**, **OpenTelemetry**) built incrementally using spec-driven AI-assisted engineering.

## Project Goals

1. **Practice AI-assisted software engineering** — drive development through concise Slice Specs, ADRs, formal contracts (Protobuf + OpenAPI), and short post-slice retrospectives.
2. **Build incrementally ("little by little")** — prove small vertical slices end-to-end before adding complexity.
3. **Explore polyglot microservices** — pair **Go** and **Rust** services communicating asynchronously over **NATS JetStream** (non-JVM) with **Protobuf (Buf)** contracts and **PostgreSQL** persistence.
4. **Integrate AI features later** — leave clean domain boundaries to add an AI-powered Forge service (e.g., Lorekeeper / `pgvector`) once the core platform is solid.

## Repository Structure

```text
.
├── AGENTS.md                  # Cross-repo AI engineering playbook & conventions
├── vision.md                  # Domain vision, roles & ubiquitous language
├── roadmap.md                 # Lightweight architecture decision summary & milestone index (live tasks on Project #4)
├── CHANGELOG.md               # Cross-repo changelog & milestone log
├── retrospectives.md          # Post-slice AI engineering lessons & pitfalls
├── adr/                       # Architecture Decision Records
├── specs/                     # Work done: living specifications of implemented services
├── notes/                     # Durable reference notes & icebox research
├── proto/                     # Shared Protobuf event & gRPC contracts (Buf)
├── openapi/                   # REST/JSON OpenAPI specs per service
├── contracts/                 # Shared MFE TypeScript & theme CSS contracts
├── bruno/                     # Native Bruno API collections & manual test recipes
├── scripts/                   # Shared tooling (coverage/mutation badges, Go HTML coverage, worktrees)
└── infra/                     # Shared local Podman Compose (Postgres + NATS + OpenBao + Grafana LGTM + Rust Edge Gateway)
```

## Service & Microfrontend Repositories (Polyrepo under `rivendell-project/`)

Each service and microfrontend lives in its own sibling repository under `rivendell-project/` and consumes `.proto`, OpenAPI, and MFE contracts from this repo (badges auto-update via `make coverage` and `make mutants` using `scripts/update-coverage-badge.sh` and `scripts/update-mutation-badge.sh`):

| Repository | Slice | Stack | Coverage | Mutation | Responsibility |
| --- | --- | --- | --- | --- | --- |
| [`rivendell-forge-identity`](https://github.com/rojoherrero/rivendell-forge-identity) | 1 | Go *(on hold — bug fixes only; Rust rewrite in Slice 13)* | ![Coverage](https://img.shields.io/badge/coverage-83.7%25-brightgreen) | — *(Slice 13)* | Authentication, Ed25519 JWT + JWKS, revocable refresh tokens, RBAC roles, identity lifecycle events |
| [`rivendell-forge-smiths`](https://github.com/rojoherrero/rivendell-forge-smiths) | 2 | Rust | ![Coverage](https://img.shields.io/badge/coverage-87.1%25-brightgreen) | ![Mutation](https://img.shields.io/badge/mutation-100.0%25-brightgreen) | Forge workforce profiles, specialties, ranks, availability, event-driven onboarding/deactivation |
| [`rivendell-forge-materials`](https://github.com/rojoherrero/rivendell-forge-materials) | 3 | Swift 6 *(frozen; Rust rewrite in Slice 12)* | ![Coverage](https://img.shields.io/badge/coverage-84.8%25-brightgreen) | — *(Slice 12)* | Raw-material ledger and atomic stock reservations (REST `:8083` + internal gRPC `:9093`) |
| [`rivendell-forge-commissions`](https://github.com/rojoherrero/rivendell-forge-commissions) | 8.1 | Go | ![Coverage](https://img.shields.io/badge/coverage-87.6%25-brightgreen) | ![Mutation](https://img.shields.io/badge/mutation-97.7%25-brightgreen) | Patron commission intake, quoting, atomic gRPC material reservations, `FORGE_SMITHS` projection, lifecycle |
| [`rivendell-forge-gateway`](https://github.com/rojoherrero/rivendell-forge-gateway) | 9 | Rust | ![Coverage](https://img.shields.io/badge/coverage-90.0%25-brightgreen) | ![Mutation](https://img.shields.io/badge/mutation-95.9%25-brightgreen) | Single-origin Edge Gateway & Lean Token-Handler BFF (`:8080`, AEAD `HttpOnly` cookies, JWKS AuthN, CSRF, rate limiting, `/bff/health`) |
| [`rivendell-forge-web`](https://github.com/rojoherrero/rivendell-forge-web) | 3 / 7 / 9 | React 19 / TS | ![Coverage](https://img.shields.io/badge/coverage-99.7%25-brightgreen) | ![Mutation](https://img.shields.io/badge/mutation-93.2%25-brightgreen) | Staff Console Host App Shell (`@module-federation/vite`, `forge_shell/*` SDK + WASM `ForgeShellBridge`, cookie BFF auth) |
| [`rivendell-forge-mf-inventory`](https://github.com/rojoherrero/rivendell-forge-mf-inventory) | 7 | React 19 / TS | ![Coverage](https://img.shields.io/badge/coverage-100.0%25-brightgreen) | ![Mutation](https://img.shields.io/badge/mutation-98.2%25-brightgreen) | Inventory MFE Remote (`/mf/inventory/*` — Materials Vault & future Slice 19 Procurement) |
| [`rivendell-forge-mf-workforce`](https://github.com/rojoherrero/rivendell-forge-mf-workforce) | 7 | React 19 / TS | ![Coverage](https://img.shields.io/badge/coverage-99.9%25-brightgreen) | ![Mutation](https://img.shields.io/badge/mutation-95.5%25-brightgreen) | Workforce MFE Remote (`/mf/workforce/*` — Forge Roster, Workbench, Identity Directory) |
| [`rivendell-forge-mf-commerce`](https://github.com/rojoherrero/rivendell-forge-mf-commerce) | 8.2 | Go + WASM *(rewriting in React/TS in Slice 15)* | ![Coverage](https://img.shields.io/badge/coverage-97.3%25-brightgreen) | — *(Slice 15)* | Commerce MFE Remote (`/mf/commerce/*` — Staff Commissions & future Slice 17 Treasury/Billing) |

*Upcoming slices (see [roadmap.md](roadmap.md) & [GitHub Project Board](https://github.com/users/rojoherrero/projects/4)):* Rewrite `rivendell-forge-materials` in Rust (Slice 12), Rewrite `rivendell-forge-identity` in Rust (Slice 13), Playwright Browser E2E & Frontend Audit (Slice 14), Rewrite `rivendell-forge-mf-commerce` in React/TS (Slice 15), Patron Portal `rivendell-forge-portal` (Slice 16), `treasury` in Rust (Slice 17), Native Android App `rivendell-forge-android` (Slice 18), `procurement` in Go (Slice 19), `lorekeeper` AI (Slice 20). *(Slices 0–11 complete.)*

## Running Locally & Default Login

```bash
cd infra
./up.sh        # rebuilds all images (--network=host) and starts the stack at http://localhost:8080
./down.sh      # stops and removes containers & network (add --reset to wipe dev volumes)
```

### Default Seeded Steward Account (Local Dev)

- **URL:** `http://localhost:8080`
- **Email / Username:** `elrond@rivendell.elf`
- **Password:** `mithril-steward-secret`
- **Role:** `steward` *(only `BOOTSTRAP_STEWARD_PASSWORD` comes from `infra/.env` and is seeded into OpenBao on first boot; steward email and display name live in `infra/config/identity.yaml`)*
