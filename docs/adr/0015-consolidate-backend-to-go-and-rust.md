# ADR 0015: Consolidate Backend Stack to Go and Rust (Freeze Swift)

- **Status:** Accepted
- **Date:** 2026-12-25
- **Supersedes:** [ADR 0010](0010-swift-service-stack-and-testing.md) (Swift Service Baseline Stack and Testing Strategy)
- **Amends:** [ADR 0008](0008-internal-grpc-boundary.md) (retires Swift as a target backend language for internal gRPC services; `materials` is scheduled for rewrite in Rust or Go)

## Context

[ADR 0001](0001-tech-stack-and-messaging.md) established **Go** and **Rust** as the backend microservice languages for **The Forge of Rivendell**. In Slice 3, [ADR 0008](0008-internal-grpc-boundary.md) and [ADR 0010](0010-swift-service-stack-and-testing.md) introduced **Swift 6** for `rivendell-forge-materials` as a polyglot experiment.

Although `rivendell-forge-materials` was implemented cleanly and meets every quality, OpenBao, and OpenTelemetry contract, real-world experience across Slices 3–9 showed that Swift 6 on Linux server-side does not add distinct architectural value to the platform:

1. **No unique backend capability:** Everything `materials` does (REST, internal gRPC, raw SQL + embedded migrations, Transactional Outbox, NATS JetStream, Ed25519 JWKS, OTel OTLP/HTTP) is already covered with more mature Linux server ecosystems in Go and Rust.
2. **Third-toolchain operational tax:** Every cross-cutting platform slice (Slice 4 coverage, Slice 5 OpenBao, Slice 6 OpenTelemetry, Slice 10 review) pays extra maintenance overhead for a single Swift service — including a hand-rolled SwiftNIO NATS publisher (to avoid system `libsodium-devel`), containerized `llvm-cov`, SwiftPM container-build quirks, and a significantly heavier `swift:6.3-noble-slim` runtime image compared to ~7–26 MB `distroless/static` Go and Rust binaries.
3. **Purposeful polyglot boundaries:** Each remaining technology in the platform serves a distinct runtime niche — **Go** and **Rust** for backend microservices & edge gateway, **TypeScript/React** + **Go/WASM** for browser microfrontends, **Kotlin/Compose** for native Android (Slice 14), and an open evaluation for AI tooling in Slice 16 (`lorekeeper`).

## Decision

1. **Freeze Swift Immediately:**
   - Do **not** build any new microservices, libraries, or modules in Swift.
   - `rivendell-forge-materials` enters **maintenance-only mode** (critical bug/contract fixes only; skip non-essential Swift refactoring during Slice 10) until rewritten.
2. **Standardize Backend Microservices on Go and Rust:**
   - Return to the [ADR 0001](0001-tech-stack-and-messaging.md) backend baseline: all backend microservices (`identity`, `smiths`, `commissions`, `gateway`, future `treasury`, `procurement`, and rewritten `materials`) use **Go** ([ADR 0006](0006-go-service-stack-and-testing.md)) or **Rust** ([ADR 0007](0007-rust-service-stack-and-testing.md)). *(Slice 16 `lorekeeper` AI may evaluate Python separately when scoped.)*
3. **Schedule Contract-Preserving Rewrite of `rivendell-forge-materials` (Rust or Go — Language TBD):**
   - Schedule the rewrite of `rivendell-forge-materials` in [dev/roadmap.md](../../dev/roadmap.md) as a dedicated full slice — **Slice 11** (after Slice 10 review and ahead of Slices 12–16, including Slice 15 `procurement` integration).
   - Finalize the target language (**Rust** `axum` + `tonic` + `sqlx` + `async-nats` vs. **Go** `net/http` + `grpc-go` + `sqlc` + `nats.go`) when Slice 11 starts.
   - Preserve 100% of external and internal contracts so zero downstream changes are required in `commissions`, `gateway`, `mf-inventory`, or `web`:
     - REST contract (`openapi/materials-v1.yaml` on `:8083`) and internal gRPC contract (`proto/forge/materials/v1/{service,events}.proto` on `:9093`).
     - PostgreSQL `materials` schema & existing migration compatibility (`materials_user`), NATS `FORGE_MATERIALS` outbox publishing, and reservation TTL sweeper semantics.
     - OpenBao `secrets_materials` + YAML config (`ADR 0011`), OpenTelemetry OTLP/HTTP (`ADR 0012`), `make coverage` (≥ 80%), `make test-integration`, and slim `distroless/static` OCI image.

## Consequences

- **Positive:** Halts further Swift investment immediately; simplifies cross-cutting work to two first-class backend toolchains (Go and Rust); sets up a zero-blast-radius rewrite of `materials` that will replace the custom NATS publisher and heavy Ubuntu Swift runtime with a standard `distroless/static` Go or Rust binary.
- **Trade-off:** `rivendell-forge-materials` remains running on Swift 6 temporarily until Slice 11 executes, and Slice 11 incurs a one-time rewrite effort on an already working service.
