# AI Engineering Retrospectives

Short post-slice reflections on what worked well when building **The Forge of Rivendell** with AI, where friction showed up, and what to refine next slice.

---

## Slice 0 & Slice 1 — Architecture Foundations + `rivendell-forge-identity` (Go)

**Date:** 2026-12-13

### What Worked Really Well
- **Interview before coding (`/grill-me` → ADRs):** Walking through decisions one branch at a time uncovered major requirements *before* writing code (starting with workforce management, dedicated Identity/AuthN service, slim `distroless`/`scratch` containers, Pragmatic Hexagonal + `UnitOfWork`, and Go `net/http` + `sqlc` + `goose`).
- **Spec + Contracts first (`specs/001`, OpenAPI, Protobuf):** Having concrete specs and contracts in `rivendell-forge-docs` meant Slice 1 compiled and passed all unit tests, real Postgres + NATS integration tests, and the 18.1 MB container build on the first run.
- **Compile-time guardrails (`buf` + `sqlc` + Go `-race`):** Running `buf lint`/`buf generate` and `sqlc generate` via Podman containers gave instant machine-verifiable feedback without polluting the host machine.
- **Native Bruno collection:** Replacing `curl` snippets with plain-text `.bru` files + post-response variable scripts made manual verification effortless and Git-diffable.

### Friction & Lessons Learned
- **Rootless Podman + `systemd-resolved` DNS:** Containers needing outbound network (`github-mcp-server`, `buf generate` remote plugins, `podman build`) needed `--network=host` on this host. Captured in `Makefile` and `compose.yml` so Slice 2 inherits it cleanly.
- **Integration test data hygiene:** Running integration tests against the shared dev Postgres left a seeded test steward behind, causing a confusing `401` on manual Bruno testing. Added `t.Cleanup` truncation so integration tests always leave the DB clean.
- **GitHub SHA-256 repos:** Creating repos on GitHub with SHA-256 requires initializing local repos with `git init --object-format=sha256` (or cloning after creation).
- **Podman OCI `HEALTHCHECK` warning:** OCI builds ignore `HEALTHCHECK` inside `Containerfile`; keep healthchecks in `compose.yml` using the binary's `--healthcheck` flag.

### Adjustments for Slice 2 (`rivendell-forge-smiths` in Rust)
- Start Slice 2 in a **fresh conversation** inside `rivendell-forge-smiths` (pointing it at `rivendell-forge-docs/AGENTS.md`, ADRs, and a new `specs/002-smiths-service.md`) to test how self-contained our documentation really is.
- Remember ADR 0005's Rust `UnitOfWork` idiom (`begin_tx() -> TxScope` with `.commit().await` / drop-to-rollback) to avoid async closure lifetime friction.
- Add `t.Cleanup` / per-test DB cleanup from the start in Rust integration tests, and add a `bruno/smiths-v1` collection alongside `openapi/smiths-v1.yaml`.

---

## Slice 2 — `rivendell-forge-smiths` (Rust)

**Date:** 2026-12-13

### What Worked Really Well
- **Upfront Rust Baseline (ADR 0007) + Spec 002:** Locking `tokio` + `axum` + `sqlx` runtime queries (`rustls`) + `async-nats` + `buf generate` (`neoeinstein-prost`) + scoped `UnitOfWork` (`Box<dyn SmithTx>`) meant the entire service compiled cleanly, passed all 14 unit tests, passed `clippy --all-targets -- -D warnings`, and passed the live Postgres + NATS integration test (`0.23s`) on the first run.
- **Zero-C pure-Rust stack paid off:** Using `rustls` (`ring`) and runtime `sqlx` queries avoided OpenSSL/`libpq` cross-linking issues and produced a **9.03 MB** non-root `distroless/static` container image.
- **Cross-service Bruno suite (`bruno/smiths-v1`):** Walking end-to-end from Go `identity` → NATS JetStream → Rust `smiths` in one Bruno collection made verifying real cross-language Protobuf + Ed25519 JWKS behavior immediate and repeatable.

### Friction & Lessons Learned
- **Alpine `musl` static linking + proc-macros:** Setting global `RUSTFLAGS="-C target-feature=+crt-static"` breaks proc-macro `.so` loading (`async-trait`). Using `--target x86_64-unknown-linux-musl` with `CARGO_TARGET_X86_64_UNKNOWN_LINUX_MUSL_RUSTFLAGS="-C target-feature=+crt-static"` cleanly separates host proc-macros from the static target binary.
- **`.containerignore` consistency:** Rust requires `.containerignore` to keep `target/` out of the build context; backfilled `.containerignore` into `rivendell-forge-identity` too for consistency and cleaner layer caching.
- **Clear Compose vs. native dev docs:** Mixing `podman-compose up -d` (which now boots all services) with `go run`/`cargo run` instructions in the same sequential guide causes port collisions (`8081`/`8082`). Highlighting `podman-compose up -d --build` as the primary path and tucking native dev behind a collapsible section made the guide unambiguous.

### Adjustments for Slice 2.5 (Reliability & Test Hardening)
- Leverage the existing Hexagonal `UnitOfWork` port in both Go (`WithinTx`) and Rust (`TxScope`) to add Transactional Outbox writes atomically without touching `domain/`.
- Add a clean test verifying that `identity` / `smiths` recover cleanly when NATS restarts while outbox rows are pending.

---

## Slice 2.5 — Reliability & Test Hardening (Outbox, DLQ, Local Daily Logs, Testcontainers Eval)

**Date:** 2026-12-13

### What Worked Really Well
- **Hexagonal `UnitOfWork` paid immediate dividends:** Moving event writes into `TxRepositories.Events` (Go) and `SmithTx::enqueue_event` (Rust) eliminated the Postgres-to-NATS dual-write window completely with **zero changes to `domain/`** and zero Protobuf/NATS leaks into `app/`.
- **Testable adapter boundaries (`OutboxStore` / `process_identity_message`):** Separating pure relay/disposition logic from live NATS/Postgres transport let us unit-test exponential backoff, partial-batch failures, poison-pill DLQ routing, and `max_deliver` exhaustion in milliseconds before hitting real JetStream.
- **Pragmatic scope cuts:** Deferring OpenTelemetry (in favor of zero-dependency UTC daily JSONL logs) and deferring Testcontainers (after checking `podman.socket` and SELinux/compile trade-offs) kept the developer loop sub-second (`0.30s` Go / `0.67s` Rust integration runs) and zero-bloat.

### Friction & Lessons Learned
- **Outbox test assertion timing:** A JetStream consumer can receive the published message *before* the outbox relay's Postgres transaction commits `published_at = NOW()`. Polling briefly for `published_at IS NULL` count to reach 0 eliminated that race cleanly.
- **Rootless Podman shared bind mounts for `distroless:nonroot`:** Sharing `./logs` across multiple non-root (`UID 65532`) containers requires lowercase `:z` (shared SELinux label, not private `:Z`) plus `userns_mode: keep-id:uid=65532,gid=65532` so log files remain owned by the host user.
- **Shared-table Rust integration tests:** When adding multiple `#[ignore]` integration tests in `tests/integration_test.rs` that assert on global `outbox_events` state, running with `--test-threads=1` avoids cross-test interference.

### Adjustments for Slice 3 (Gateway, Web UI & Next Domain Service)
- Keep `X-Request-Id` / `correlation_id` propagation consistent from the API Gateway all the way through HTTP/gRPC headers, JSONL logs, and `outbox_events.correlation_id`.
- Before writing the first Swift service (`materials`), lock a concise Swift Baseline ADR (matching ADR 0006/0007) covering Hummingbird/Vapor, `grpc-swift-2`, Postgres migrations, `LOG_DIR` daily JSONL logging, and static `musl` OCI builds.

---

## Slice 3 (Part 1) — Single-Origin Caddy Gateway & `rivendell-forge-web`

**Date:** 2026-12-13

### What Worked Really Well
- **OpenAPI → TypeScript codegen (`openapi-typescript` + `openapi-fetch`):** Generating `src/api/gen/{identity,smiths}.d.ts` directly from `rivendell-forge-docs/openapi/` gave instant compile-time safety across every endpoint and parameter with zero hand-written DTO drift—100% symmetric with `buf generate` for Protobuf.
- **Containerized Node 22 `Makefile` (`--userns=keep-id`):** Running `install`, `gen-api`, `typecheck`, `lint`, `test`, and `build` inside `node:22-alpine` kept the host completely free of Node/npm installations while producing host-owned files.
- **Zero-code Caddy gateway (`:8080`):** Single-origin routing + automatic `X-Request-Id` injection took ~35 lines of `Caddyfile` with zero CORS hacks and zero coupling to custom BFF body rewriting.

### Friction & Lessons Learned
- **Go `defer pool.Close()` vs. `t.Cleanup`:** In `identity_integration_test.go`, `defer pool.Close()` ran *before* `t.Cleanup` truncate, silently leaving test rows in Postgres. Switching to `t.Cleanup(pool.Close)` before the truncate `t.Cleanup` fixed LIFO teardown order.
- **Ephemeral Ed25519 key with static `kid` across container restarts:** When `identity` restarts without `JWT_SIGNING_PRIVATE_KEY` set, it generates a new ephemeral key under the same `kid`, causing `smiths` to keep verifying against its cached public key until TTL expiry. Pinning a dev key in `compose.yml` or refreshing JWKS on signature verification failure (rate-limited by `min_refresh_interval`) will eliminate this in Slice 3 Part 2.
- **`openapi-fetch` captures `globalThis.fetch` at client creation:** Passing `fetch: (req) => globalThis.fetch(req)` to `createClient` ensures Vitest `vi.spyOn(globalThis, "fetch")` intercepts all calls cleanly.

---

## Slice 3 (Part 2) — Materials Service (Swift 6) & Materials Vault UI (2026-12-13)

### What Worked Well
- **Pure Swift 6 Hexagonal stack (`Hummingbird 2` + `grpc-swift-2` + `postgres-nio`):** Compiled cleanly on the first full pass under Swift 6 strict concurrency (only one shadowed `Swift.max` call) and passed live Postgres + NATS + HTTP + `grpc-swift-2` integration tests in `0.32s`.
- **Zero-C-dependency NATS 2.x producer in SwiftNIO:** Replacing `nats-io/nats.swift` with ~180 lines of pure SwiftNIO NATS 2.x wire protocol (`CONNECT`/`SUB`/`HPUB`/`Nats-Msg-Id`/`PubAck`) eliminated `libsodium-devel` C header dependencies across both Fedora host builds and Ubuntu `swift:6.3-noble` OCI containers.
- **Contract-first OpenAPI + Protobuf symmetry:** Adding `openapi/materials-v1.yaml` and `proto/forge/materials/v1/{service,events}.proto` plugged cleanly into Caddy (`:8080`), Bruno, and `rivendell-forge-web` (`make gen-api`) with zero hand-written DTO drift.

### Surprises & Pitfalls (Notes for Future Services)
- **`nats-io/nats.swift` pulls in system `libsodium-devel`:** `nats.swift 0.5.0` → `nkeys.swift` → `swift-sodium` fails on Linux without `libsodium-devel` installed. For Swift services that only need JetStream publishing (or basic pub/sub), a pure SwiftNIO NATS 2.x adapter avoids native C packaging friction completely.
- **SwiftPM `Containerfile` requires `Tests/` directory presence:** Copying only `Sources/` without `Tests/` caused SwiftPM to scan `/src` for the declared `testTarget` and fail with overlapping sources. Copying `Tests ./Tests` before `swift build -c release --product ...` keeps the target layout valid without compiling tests.
- **`swift-service-lifecycle` graceful shutdown vs. `Task.isCancelled`:** `ServiceGroup` signals graceful shutdown *before* cancelling tasks; background loops (`OutboxRelay`, `ReservationSweeper`) must wrap their loops in `cancelWhenGracefulShutdown { ... }` so `SIGTERM` exits cleanly in milliseconds instead of hitting Podman's 10-second `SIGKILL` timeout.
- **Async teardown in Swift tests (`defer { Task { ... } }`):** Just like Go's `defer pool.Close()` pitfall, spawning an unstructured `Task` inside `defer` races with `pgClient` shutdown and leaves test rows behind. Always `await` cleanup queries explicitly before shutting down the Postgres client.
