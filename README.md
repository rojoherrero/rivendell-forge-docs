# The Forge of Rivendell — Architecture, Contracts & Specs

Central documentation, contracts, and local-infrastructure hub for **The Forge of Rivendell**, a polyglot microservices system (**Go** + **Rust**, **PostgreSQL**, **NATS JetStream**) built incrementally using spec-driven AI-assisted engineering.

## Project Goals

1. **Practice AI-assisted software engineering** — drive development through concise Slice Specs, ADRs, formal contracts (Protobuf + OpenAPI), and short post-slice retrospectives.
2. **Build incrementally ("little by little")** — prove small vertical slices end-to-end before adding complexity.
3. **Explore polyglot microservices** — pair **Go** and **Rust** services communicating asynchronously over **NATS JetStream** (non-JVM) with **Protobuf (Buf)** contracts and **PostgreSQL** persistence.
4. **Integrate AI features later** — leave clean domain boundaries to add an AI-powered Forge service (e.g., Lorekeeper / `pgvector`) once the core platform is solid.

## Repository Structure

```text
.
├── AGENTS.md                  # Cross-repo AI engineering playbook & conventions
├── docs/
│   ├── vision.md              # Domain vision, roles & ubiquitous language
│   ├── retrospectives.md      # Post-slice AI engineering lessons & pitfalls
│   └── adr/                   # Architecture Decision Records
├── specs/                     # Work done: living specifications of implemented services
├── proto/                     # Shared Protobuf event & gRPC contracts (Buf)
├── openapi/                   # REST/JSON OpenAPI specs per service
├── bruno/                     # Native Bruno API collections & manual test recipes
├── infra/                     # Shared local Podman Compose (Postgres + NATS + Caddy)
└── dev/                       # Work to be done: roadmap (with icebox) & active/planned slices
```

## Service Repositories (Polyrepo under `rivendell-project/`)

Each service lives in its own sibling repository under `rivendell-project/` and consumes `.proto` / OpenAPI contracts from this repo:

1. **[`rivendell-forge-identity`](https://github.com/rojoherrero/rivendell-forge-identity)** *(Slice 1 — Go)*: Authentication, Ed25519 JWT + JWKS, revocable refresh tokens, RBAC roles, identity lifecycle events.
2. **[`rivendell-forge-smiths`](https://github.com/rojoherrero/rivendell-forge-smiths)** *(Slice 2 — Rust)*: Forge workforce profiles, specialties, ranks, availability, event-driven onboarding/deactivation.
3. **[`rivendell-forge-web`](https://github.com/rojoherrero/rivendell-forge-web)** *(Slice 3 — React/TypeScript)*: Single-origin Dark Elven Twilight Forge UI behind the Caddy gateway (`:8080`).
4. **[`rivendell-forge-materials`](https://github.com/rojoherrero/rivendell-forge-materials)** *(Slice 3 — Swift 6)*: Raw-material ledger and atomic stock reservations (REST `:8083` + internal gRPC `:9093`).
5. **[`rivendell-forge-commissions`](https://github.com/rojoherrero/rivendell-forge-commissions)** *(Slice 8 — Go, Planned)*: Patron commission intake, staff quoting/approval, atomic material reservation via internal gRPC (`materials:9093`), local smith read-model coordination (`FORGE_SMITHS`), and commission lifecycle tracking.
6. *Upcoming slices (see [dev/roadmap.md](dev/roadmap.md))*: Microfrontends Evolution (Slice 7), `commissions` (Slice 8), Patron Portal `rivendell-forge-portal` (Slice 9), `treasury` (Slice 10), Edge Gateway Evolution (Slice 11), Native Android App `rivendell-forge-android` (Slice 12), `procurement` (Slice 13), `lorekeeper` AI (Slice 14). *(Slices 4–6 complete: SOLID refactoring & ≥ 80% coverage, Externalized YAML Config & OpenBao Secrets Vault, and OpenTelemetry + Grafana LGTM observability.)*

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
- **Role:** `steward` *(overridable via `BOOTSTRAP_STEWARD_EMAIL`, `BOOTSTRAP_STEWARD_NAME`, and `BOOTSTRAP_STEWARD_PASSWORD` in `infra/.env`)*
