# Architecture Decision Records (ADRs)

This directory records key architectural decisions made for the Forge of Rivendell.

## Index

| ADR | Title | Status |
| --- | --- | --- |
| [0001](0001-tech-stack-and-messaging.md) | Core Technology Stack and NATS JetStream | Accepted |
| [0002](0002-polyrepo-and-contracts.md) | Polyrepo Topology, Protobuf (Buf), and REST/OpenAPI | Accepted |
| [0003](0003-auth-and-workforce-boundary.md) | Dedicated Identity Service and Event-Driven Smiths Workforce | Accepted |
| [0004](0004-local-infra-and-messaging-reliability.md) | Local Infrastructure, Schema Isolation, and Messaging Reliability | Accepted |
| [0005](0005-service-internal-architecture.md) | Pragmatic Hexagonal Architecture and Unit of Work | Accepted |
| [0006](0006-go-service-stack-and-testing.md) | Go Service Baseline Stack and Testing Strategy | Accepted |
| [0007](0007-rust-service-stack-and-testing.md) | Rust Service Baseline Stack and Testing Strategy | Accepted |
| [0008](0008-internal-grpc-boundary.md) | Internal Synchronous gRPC Protocol Boundary | Accepted |
| [0009](0009-web-ui-and-gateway-baseline.md) | Web UI and Single-Origin Gateway Baseline | Accepted *(Amended by [0013](0013-microfrontends-architecture.md), [0014](0014-edge-gateway-and-lean-bff.md))* |
| [0010](0010-swift-service-stack-and-testing.md) | Swift Service Baseline Stack and Testing Strategy | Superseded by [0015](0015-consolidate-backend-to-go-and-rust.md) |
| [0011](0011-config-and-secrets-vault.md) | Externalized YAML Configuration and OpenBao Secrets Vault | Accepted *(Extended by [0017](0017-environment-scoped-boot-modes.md))* |
| [0012](0012-opentelemetry-and-distributed-observability.md) | OpenTelemetry and Distributed Observability | Accepted |
| [0013](0013-microfrontends-architecture.md) | Microfrontends Architecture for the Staff Console | Accepted *(Amended by [0016](0016-standardize-mfes-on-react-retire-wasm-crud.md))* |
| [0014](0014-edge-gateway-and-lean-bff.md) | Unified Rust Edge Gateway and Lean BFF | Accepted |
| [0015](0015-consolidate-backend-to-go-and-rust.md) | Consolidate Backend Stack to Go and Rust (Freeze Swift) | Accepted |
| [0016](0016-standardize-mfes-on-react-retire-wasm-crud.md) | Standardize Staff Console Microfrontends on React 19 / TypeScript (Retire WASM CRUD UIs) | Accepted |
| [0017](0017-environment-scoped-boot-modes.md) | Environment-Scoped Boot Modes and Selective Local Development | Accepted |

## Status Lifecycle

- **Proposed** — Under discussion; open for revision.
- **Accepted** — Agreed upon and active.
- **Superseded** — Replaced by a newer ADR (link to it).
