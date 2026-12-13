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
│   └── adr/                   # Architecture Decision Records
├── specs/                     # Concise vertical-slice specifications
├── proto/                     # Shared Protobuf event contracts managed with Buf
├── openapi/                   # REST/JSON OpenAPI specs per service
├── bruno/                     # Native Bruno API collections & manual test recipes
├── infra/                     # Shared local Podman Compose (Postgres + NATS)
└── dev/                       # Active working proposals, progress log & AI retrospectives
```

## Service Repositories (Polyrepo under `rivendell-project/`)

Each microservice lives in its own sibling repository under `rivendell-project/` and consumes `.proto` contracts from this repo via local `buf generate`:

1. **[`rivendell-forge-identity`](https://github.com/rojoherrero/rivendell-forge-identity)** *(Slice 1 — Go, Complete)*: Authentication, Ed25519 JWT + JWKS, revocable refresh tokens, RBAC roles, identity lifecycle events.
2. **[`rivendell-forge-smiths`](https://github.com/rojoherrero/rivendell-forge-smiths)** *(Slice 2 — Rust, Complete)*: Forge workforce profiles, specialties, ranks, availability, event-driven onboarding/deactivation.
3. *Future services*: `commissions`, `materials` *(Swift + internal gRPC)*, `workshop`, `lorekeeper` (AI).
