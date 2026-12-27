# ADR 0008: Internal Synchronous gRPC Protocol Boundary

- **Status:** Accepted
- **Date:** 2026-12-13

## Context

[ADR 0002](0002-polyrepo-and-contracts.md) established **REST/JSON + OpenAPI** for external HTTP APIs and **NATS JetStream + Protobuf (Buf)** for asynchronous domain events. As The Forge of Rivendell grows beyond Slices 1–2 into bounded contexts such as `commissions`, `materials`, and `workshop`, some internal service-to-service interactions naturally require an immediate, strongly typed synchronous response (for example, checking and reserving scarce mithril stock in `materials` before confirming a commission).

Because we already maintain shared `.proto` contracts with Buf v2, and our target native non-JVM languages (**Go**, **Rust**, and **Swift** for the future `materials` service) all provide pure-language, zero-C++ gRPC implementations, adding internal gRPC requires zero extra infrastructure—provided we enforce a strict boundary so protocols do not overlap haphazardly.

## Decision

1. **Three-Protocol Responsibility Boundary:**
   - **REST / JSON + OpenAPI (`openapi/`):** External, browser, API Gateway, and human-facing HTTP APIs.
   - **NATS JetStream + Protobuf (`proto/forge/<domain>/v1/events.proto`):** Asynchronous domain events for decoupled, durable state propagation (**default choice** for cross-service integration).
   - **gRPC + Protobuf (`proto/forge/<domain>/v1/service.proto`):** Internal **service-to-service synchronous RPC**, reserved strictly for commands/queries that genuinely require an immediate, strongly typed answer.
2. **Shared Contract Management & Pure-Language Stacks:**
   - Authoritative gRPC `service` definitions live in `rivendell-forge-docs/proto/` under `forge/<domain>/v1/service.proto`, validated with `buf lint` / `buf breaking` and generated locally per service via `buf generate`.
   - Services use pure-language gRPC libraries (zero C++ `libgrpc` dependency, preserving slim static `distroless`/`scratch` containers):
     - **Go:** `google.golang.org/grpc`
     - **Rust:** `tonic`
     - **Swift (`materials` service):** `grpc-swift-2` (paired with Hummingbird 2 or Vapor 4, `postgres-nio`, and Swift 6 Static Linux `musl` container builds; a full Swift baseline ADR will be locked before implementing `materials`).
3. **Architectural & Operational Guardrails:**
   - **Shallow synchronous calls:** Keep internal gRPC hops shallow (maximum 1 hop where possible) with mandatory client deadlines/timeouts. Anything that can be eventually consistent stays on NATS JetStream.
   - **Hexagonal isolation ([ADR 0005](0005-service-internal-architecture.md)):** Generated gRPC server stubs and clients live strictly inside `adapter/grpc/` (or `adapter/<target>_grpc/`); `domain/` and `app/` remain completely free of gRPC and Protobuf imports.
   - **Auth & correlation propagation:** Forward `authorization` (Ed25519 Bearer JWT) and `x-request-id` (and optional OpenTelemetry trace context if/when adopted later) via gRPC metadata headers, verified statelessly with cached JWKS.
   - **Developer ergonomics:** Expose gRPC health checking (`grpc.health.v1`) and dev-mode server reflection so internal RPCs can be exercised directly with **Bruno** (native gRPC support) or `grpcurl`.
4. **Planned Adoption (`materials` in Swift) & No Retroactive Churn on Slices 1–2:**
   - Existing `identity` and `smiths` services keep their REST + NATS interfaces unchanged.
   - The planned **`materials`** service (scarce raw-material ledger & atomic stock reservations) will be implemented in **Swift** and serve as the first service exposing an internal gRPC API (`forge.materials.v1`) alongside a lightweight REST admin surface.

## Consequences

- **Zero new infrastructure:** Reuses our existing `proto/` + Buf workflow and container network over HTTP/2.
- **Intentional polyglot practice:** Lets us exercise REST, async JetStream events, and internal gRPC side by side with clear rules for when to choose each.
- **Controlled coupling:** Shallow-hop and deadline guardrails prevent synchronous RPC cascades while eliminating awkward request-reply workarounds on NATS for immediate atomic checks.
