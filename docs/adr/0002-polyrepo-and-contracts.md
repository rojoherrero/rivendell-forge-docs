# ADR 0002: Polyrepo Topology, Protobuf (Buf), and REST/OpenAPI

- **Status:** Accepted
- **Date:** 2026-12-13

## Context

With multiple microservices split across Go and Rust, we need a clear repository layout and contract strategy that prevents cross-language drift while remaining practical for incremental local development and AI-assisted coding.

## Decision

1. **Polyrepo Topology:**
   - Maintain **`rivendell-forge-docs`** as the central hub for architecture docs, ADRs, Slice Specs, shared contracts, and local development infrastructure.
   - Create **one repository per microservice** (e.g., `rivendell-forge-identity`, `rivendell-forge-smiths`).
2. **Async Event Contracts — Protobuf via Buf:**
   - Store authoritative `.proto` event definitions in `rivendell-forge-docs/proto/` managed with **Buf** (`buf lint`, `buf breaking`).
   - Each service repository runs local `buf generate` against a pinned path or git tag of `rivendell-forge-docs` to produce strongly typed Go structs or Rust (`prost`) types.
   - No external schema registry (e.g., BSR) or CI package publishing is required upfront; Buf allows migrating to BSR later without rewriting schemas.
3. **Synchronous/External APIs — REST/JSON + OpenAPI:**
   - External HTTP endpoints expose **REST/JSON**, documented with OpenAPI specs in `rivendell-forge-docs/openapi/`.
   - Keeps local testing trivial (`curl`, HTTP clients, future web UI) and maps cleanly to standard Go HTTP servers and Rust (`axum`), while Protobuf enforces strict typing on the async NATS bus.

## Consequences

- Narrative specs, ADRs, OpenAPI files, and `.proto` contracts live together in one repo, giving both humans and AI agents a single source of truth.
- Polyrepo enforces real microservice decoupling—services cannot accidentally import internal packages from one another.
- Requires keeping pinned contract revisions updated in each service repo whenever schemas evolve.
