# ADR 0001: Core Technology Stack and NATS JetStream

- **Status:** Accepted
- **Date:** 2026-12-13

## Context

The Forge of Rivendell is a spare-time polyglot microservices project designed to practice AI-assisted software engineering while building an event-driven distributed system incrementally.

Constraints:
- Services implemented in **Go** and **Rust**.
- **PostgreSQL** as the relational database.
- Asynchronous communication using a **non-JVM** message broker with a lightweight local footprint.

## Decision

1. **Languages:** Use **Go** and **Rust** across microservices—starting with **Go** for `identity` (Slice 1) and **Rust** for `smiths` (Slice 2).
2. **Persistence:** Use **PostgreSQL** for all services (with strict schema/role isolation per service; see [ADR 0004](0004-local-infra-and-messaging-reliability.md)). PostgreSQL also leaves the door open for `pgvector` when we add AI features later.
3. **Message Broker:** Adopt **NATS JetStream** as the asynchronous message broker.
   - Single lightweight Go binary (zero JVM overhead, fast container startup).
   - Mature Go (`nats.go`) and Rust (`async-nats`) clients.
   - Supports both lightweight pub/sub and durable streams, consumer groups, explicit acks, and replay.

## Alternatives Considered

- **RabbitMQ (Erlang/OTP):** Strong classic queue routing and web UI, but heavier than NATS and less natural for stream replay.
- **Redpanda (C++):** Kafka-compatible without the JVM, but heavier locally and adds unnecessary Kafka consumer-group boilerplate for early slices.

## Consequences

- Local development stays fast and low-memory on a single machine.
- Event subjects will follow a clean, consistent JetStream hierarchy (e.g., `forge.identity.v1.created`, `forge.smiths.v1.updated`).
