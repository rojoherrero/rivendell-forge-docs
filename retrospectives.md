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


---

## Slice 4 — Refactoring, Code Quality, Coverage & Ephemeral Test Infra (2026-12-14 to 2026-12-18)

### Quantitative Outcomes Across All 4 Applications

| App / Repo | Stack | Max Source File (Before → After) | Unit Tests | Whole-Repo Coverage (Before → After) | Core / Non-DB Coverage |
| --- | --- | --- | ---: | --- | --- |
| `rivendell-forge-web` (4.1) | React 19 / TS | 835 → **338 LOC** | 4 → **31** | 55.61% → **96.65%** lines | **96.65%** |
| `rivendell-forge-materials` (4.2) | Swift 6 | 836 → **273 LOC** | 6 → **30** | 29.16% → **81.23%** lines | **99.33%** |
| `rivendell-forge-identity` (4.3) | Go 1.27 | 539 → **252 LOC** | 12 → **full suites** | 30.0% → **80.04%** stmts | **87.61%** (`internal/`) |
| `rivendell-forge-smiths` (4.4) | Rust 1.100 | 544 → **321 LOC** | 20 → **42** | 58.37% *(incl. tests)* → **80.44%** *(pure prod)* | **97–100%** (`domain`/`app`/`http`/`jwks`) |

### What Worked Really Well
- **3-step safety rhythm per repo (`make coverage` baseline → SOLID/DIP split → unit test expansion):** Pausing feature work to enforce a hard 350 LOC ceiling and narrow consumer-defined DIP traits (`sqlcgen.Querier`, `AuthUseCases`/`IdentityUseCases`, `SmithUseCases`, `IdentityEventHandler`, Swift repository/publisher protocols) eliminated every god-file and pushed all 4 repos past **80%+ whole-repo** coverage with zero wire-contract or DB-schema regressions.
- **Uniform `make coverage` contract across 4 ecosystems:** Every repo now exposes `make coverage` emitting terminal summaries, `coverage/index.html`, and machine-readable profiles (`lcov.info` / `coverage.out`), with `coverage/` excluded from Git and container build contexts.
- **Polyglot ephemeral `tmpfs` integration stack (`infra/compose.test.yml` + `infra/run-with-test-infra.sh` — Slice 4.5):** Booting RAM-backed Postgres (`:5433`) + NATS JetStream (`:4223`/`:8223`) via one shared shell wrapper gave identical zero-friction isolation across Go (`1.38s`), Rust (`0.61s`), and Swift (`0.36s`) without Testcontainers SDK drift or wiping live dev data.
- **JWKS parity across services:** Implementing rate-limited refresh-on-`InvalidSignature` in `smiths` (matching `materials`) closed the Slice 3 ephemeral-key restart pitfall and was verified against an in-process Axum JWKS server.

### Friction & Lessons Learned
- **SELinux mount labels when dev & test Compose stacks coexist:** Using private `:ro,Z` on `./postgres/init` caused label contention if both `compose.yml` and `compose.test.yml` ran concurrently. Switching both to shared `:ro,z` lets `make test-integration` run safely alongside the live dev stack.
- **Postgres TCP readiness vs. initdb Unix socket:** During first boot of `postgres:17-alpine`, `pg_isready` without `-h 127.0.0.1` can return ready on the temporary initdb Unix socket before `01-init-schemas.sh` finishes and TCP starts. Explicitly probing `pg_isready -h 127.0.0.1 -p 5432` plus NATS `http://127.0.0.1:8223/healthz` prevents flaky startup races.
- **Go test caching on integration tests:** `go test -tags=integration ./...` caches passing runs when Go source files haven't changed even if test infra changed; passing `-count=1` guarantees live execution every time.
- **`podman-compose` build networking:** Newer `podman-compose` versions can ignore `build.network: host` inside `compose.yml`; invoking `podman-compose --podman-build-args="--network=host" up -d --build` guarantees `go mod download`, `npm ci`, and `swift package resolve` have reliable host DNS resolution.

### Adjustments for Slice 5 (OpenTelemetry & Distributed Observability)
- With SOLID boundaries, DIP traits, `make coverage`, and isolated `make test-integration` now uniform across Go, Rust, and Swift, Slice 5 instrumentation can proceed cleanly in parallel across services while keeping `OTEL_EXPORTER_OTLP_ENDPOINT` zero-overhead when unset.

---

## Slice 5 — Externalized YAML Configuration & OpenBao Secrets Vault

### What Worked Well
- **Vault-agnostic `*_FILE` contract across 3 languages:** Keeping OpenBao completely outside Go, Rust, and Swift binaries (rendered once at startup by `openbao-init` + `bao agent` with `exit_after_auth = true` into per-service RAM-backed `tmpfs` volumes) gave us real secret isolation (`0400`, UID `65532`), persistent Ed25519 JWT signing keys across restarts, and zero sidecar overhead — while keeping unit and `compose.test.yml` integration suites 100% Vault-free.
- **Uniform polyglot config design:** Applying the exact same 4-layer precedence (`default.yaml` → `CONFIG_FILE` → env → `*_FILE`), Go-style duration strings (`ms`/`s`/`m`/`h`), strict unknown-key rejection, secret-free `--healthcheck`, and credential-redacting startup logs across Go (`internal/config`), Rust (`src/config`), and Swift 6 (`Sources/MaterialsCore/Config`) made each subsequent service faster and more predictable to implement and review.
- **SRP splits & coverage gains:** Splitting config loaders into cohesive sub-modules (`schema`, `loader`, `env`, `validate`, `duration`) + splitting `smiths`'s `adapter/jwks` into `cache.rs` and `mod.rs` kept every production file cleanly ≤ 250 LOC and raised unit coverage in all three backend repos (`identity` 82.8%, `smiths` 82.32%, `materials` 83.58%).

### Pitfalls & Learnings
- **Rootless Podman `tmpfs` refcount & one-shot `depends_on`:** Named `tmpfs` volumes unmount if their active mount count drops to `0`, so holding `:ro` references on the long-lived `openbao` container preserves rendered secrets after `openbao-init` exits. Also, `podman restart <service>` rejects restarting containers whose `depends_on` includes an exited one-shot container (`openbao-init`); using `infra/up.sh --no-build` cleanly re-runs idempotent `openbao-init` and restarts services while preserving persistent OpenBao keys.
- **Strict YAML rejection differs by ecosystem:** Go's `yaml.NewDecoder.KnownFields(true)` and Rust's `#[serde(deny_unknown_fields)]` enforce unknown-key rejection natively, whereas Swift's `Yams` `YAMLDecoder` ignores unknown keys by default — requiring an explicit `Yams.compose_all(yaml:)` AST key-allowlist pass to reject typos and accidental plaintext secrets (`database.password`) in YAML.
- **Percent-encoding generated DB passwords:** Random secrets from OpenBao can include URI-reserved characters (`@`, `:`, `/`, `?`, `#`, `%`), so building PostgreSQL URIs via `net/url.UserPassword` (Go), `url::Url::set_password` (Rust), and RFC 3986 `percentEncodedPassword` (Swift) prevents silent DSN breakage.
- **Cleaning stale `cargo-llvm-cov` artifacts after file-to-directory refactors:** Replacing `src/config.rs` with `src/config/mod.rs` left stale profdata referencing `config.rs` until running `cargo llvm-cov clean`.

### Process / Engineering Adjustments
- Future backend services (`commissions`, `treasury`, `procurement`, `lorekeeper`) should copy the established Slice 5 config + OpenBao AppRole/`tmpfs` template from day one, including secret-redacting startup logs and strict YAML key validation.

---

## Slice 6 — OpenTelemetry & Distributed Observability (2026-12-19 to 2026-12-20)

### Quantitative Outcomes & Verification Across All 4 Repositories

| Repo / Stream | Stack | OTel Signal Stack | Unit Tests / Lint | Whole-Repo Coverage | Max Modified File | Ephemeral Integration |
| --- | --- | --- | --- | ---: | ---: | --- |
| `rivendell-forge-docs` (6.1) | Compose + Caddy 2 | Grafana `otel-lgtm` (Tempo + Loki, `lgtm_data`) + Caddy OTLP/HTTP tracing snippets | `caddy validate` + `caddy adapt` PASS | N/A | N/A | Full-stack E2E + restart persistence + no-op PASS |
| `rivendell-forge-identity` (6.2) | Go 1.27 | `otel v1.48.0` + `otlptracehttp` + `otlploghttp` + `otelslog` (`MultiHandler`) | `make vet` & `make test -race` PASS | **83.7%** stmts | **246 LOC** | `make test-integration` PASS |
| `rivendell-forge-smiths` (6.3) | Rust 1.100 | `opentelemetry 0.33` + `tracing-opentelemetry 0.34` + `opentelemetry-appender-tracing` over pure-Rust `reqwest`/`rustls` | `make fmt`, `make lint` (0 warn), **69/69** PASS | **81.04%** pure prod lines | **299 LOC** | `make test-integration` **2/2** (`0.64s`) |
| `rivendell-forge-materials` (6.4) | Swift 6 | `swift-distributed-tracing 1.8.0` + `swift-otel 1.6.1` (`MultiplexLogHandler`) | `make build` (0 warn), **51/51** PASS | **84.81%** lines | **268 LOC** | `make test-integration` PASS (`0.431s`) |

### What Worked Really Well
- **Contract-first multi-agent parallel waves:** Freezing ADR 0012, Spec 006, and the exact cross-service contract (`observability:` YAML, `OTEL_*` Layer-3 overrides, OTLP/HTTP endpoints, `outbox_events` columns, lowercase NATS `HPUB` headers, `/healthz`/`/readyz` exclusions, JSONL `trace_id`/`span_id`) in Wave 0 enabled 4-way zero-overlap parallel implementation in Wave 1 (Coordinator on `infra/` + 3 language-specific subagents on Go, Rust, and Swift), followed by strict serial ownership of `compose.test.yml` (Wave 2) and full OCI builds + E2E (Wave 3). All 4 services interoped cleanly across language boundaries on first boot.
- **Hexagonal adapter boundary held firm:** Capturing ambient trace context exclusively in Postgres/HTTP/gRPC/NATS adapters kept `domain/`, `app/`, and `proto/forge/common/v1/envelope.proto` 100% free of OpenTelemetry dependencies across Go, Rust, and Swift, while rendering unified multi-hop Tempo waterfalls (5-span Gateway → Go Identity → Outbox → NATS → Rust Smiths; 4-span Gateway → Swift Materials → Outbox → NATS).
- **Single-protocol OTLP/HTTP + pure-Rust TLS discipline:** Standardizing on OTLP/HTTP Protobuf (`http://otel-lgtm:4318/v1/{traces,logs}`) across Caddy, Go, Rust, and Swift avoided gRPC v1/v2 conflicts in Swift (`grpc-swift-2`) and let Rust reuse its existing pure-Rust `reqwest 0.12` (`rustls` + `ring`) client with zero OpenSSL, zero `aws-lc-sys`, and zero `tonic` in the static `musl` binary.
- **Zero-overhead opt-in observability:** Default `./up.sh` runs without `otel-lgtm`, installs silent no-op tracers/local-only logging, and produces zero OTLP errors, while `./up.sh --observability` brings up persistent Grafana LGTM (`:3000`, `lgtm_data:/data`) unifying Tempo traces and Loki structured logs across restarts.

### Friction & Lessons Learned (Real Wave 3 E2E Catches)
- **Caddy 2.x native `tracing` speaks OTLP/HTTP, not gRPC:** Even though the initial Compose wiring pointed Caddy at `:4317`, live E2E immediately revealed Caddy 2.x's native `tracing` directive exports OTLP/HTTP; switching `GATEWAY_OTEL_ENDPOINT` to `http://otel-lgtm:4318` made root Gateway spans appear in Tempo immediately.
- **Swift `swift-otel` exporter self-tracing loop:** Calling `OTel.makeLoggingBackend` *after* `InstrumentationSystem.bootstrap(tracingBackend.factory)` caused the log exporter's internal `AsyncHTTPClient` to snapshot the active tracer and self-trace its own `POST /v1/logs` exports. Constructing *both* `makeTracingBackend` and `makeLoggingBackend` before `InstrumentationSystem.bootstrap` (and wiring a standalone `JSONDailyLogHandler` as OTel's `diagnosticLogger`) eliminated self-tracing and log feedback loops completely.
- **Rust OTLP log bridge span correlation & target recursion:** Pairing `OpenTelemetryTracingBridge` with explicit active `tracing-opentelemetry` span context attachment and filtering internal `opentelemetry`/`hyper`/`reqwest` targets gave 1-click Loki ↔ Tempo correlation without recursive export noise.
- **Live E2E remains non-negotiable after parallel waves:** Every unit and isolated integration suite passed in Waves 1–2, yet the Wave 3 full-stack E2E pass against live Grafana LGTM caught two real cross-component telemetry bugs (Caddy protocol + Swift exporter bootstrap order) before merge.

### Adjustments for Slice 7 (`commissions`)
- Bootstrap every new backend service with the combined Slice 5 (YAML + OpenBao `*_FILE`) and Slice 6 (`observability:` + `OTEL_*` + outbox `traceparent`/`tracestate` + OTLP/HTTP traces & logs) template from day one.
- Exercise `rivendell-forge-materials`'s `GRPCTracingInterceptor` (`:9093`) live end-to-end when `commissions` introduces the first cross-service internal gRPC call (`ReserveMaterial`).


---

## Slice 7 — Microfrontends Evolution & WASM-Ready Shell Bridge (2026-12-24)

### Quantitative Outcomes Across Frontend Polyrepos

| Repo | Role | Static Runtime | OCI Image / RAM | Unit Tests | Line Coverage | Max Source File |
| --- | --- | --- | --- | ---: | ---: | ---: |
| `rivendell-forge-web` | Host App Shell (`forge_shell/*` + WASM bridge) | `static-web-server:3.0.0-beta.6` (rootless) | **9.84 MB** / ~9.9 MB | **22/22** | **95.83%** | **258 LOC** |
| `rivendell-forge-mf-inventory` | Inventory Remote (`mf_inventory`, `/mf/inventory/*`) | `static-web-server:3.0.0-beta.6` (rootless) | **9.84 MB** / ~9.9 MB | **5/5** | **97.57%** | **262 LOC** |
| `rivendell-forge-mf-workforce` | Workforce Remote (`mf_workforce`, `/mf/workforce/*`) | `static-web-server:3.0.0-beta.6` (rootless) | **9.88 MB** / ~9.9 MB | **11/11** | **96.18%** | **337 LOC** |

### What Worked Really Well
- **Dual-capable Host (`forge_shell/*` + `ForgeShellBridge`):** Keeping ergonomic React Module Federation (`@module-federation/vite` with shared React/Router/TanStack Query singletons) for React remotes while shipping `<ImperativeRemoteMount>` + zero-React `authorizedFetch` (sharing the exact same single-flight `401` refresh lock) lets Slice 8+ remotes (e.g., `mf-commerce`) be written natively in **Rust + WebAssembly** (Leptos/Yew) with zero Host rewrite.
- **Rootless Rust `static-web-server:3.0.0-beta.6`:** Replacing `caddy:2-alpine` (~47 MB) inside internal frontend containers cut every frontend OCI image to **~9.8 MB** (~5× smaller) and ~9.9 MB RAM while gaining native `sws.toml` glob `Cache-Control`, gzip/brotli/zstd, `application/wasm` MIME, and built-in `/livez`/`/readyz` — keeping Caddy strictly on the `:8080` Edge Gateway.
- **Self-contained polyrepo contract sync (`make gen-contracts`):** Copying `contracts/mfe/{forge-shell-v1.d.ts,twilight-forge-theme.css}` into committed `src/contracts/` mirrored `buf generate` / `make gen-api` and kept all 3 `Containerfile`s 100% self-contained.

### Pitfalls & Learnings
- **`bundleAllCSS: true` + standalone dev CSS in `@module-federation/vite`:** Leaving `bundleAllCSS` unset skips remote CSS injection completely, whereas `bundleAllCSS: true` bundles *every* CSS asset referenced by `index.html` into each exposed module. Guarding `src/dev/standalone.css` behind `if (import.meta.env.MODE === "standalone") void import("./standalone.css")` tree-shakes standalone Preflight CSS out of production builds so remotes inject only a single Preflight-free Tailwind v4 utility chunk.
- **SWS v3 `page-fallback` applies to `GET` (not `HEAD`):** Probing SPA routes with `curl -sI` (`HEAD`) returns `404`, while `GET` with `Accept: text/html` serves `/public/index.html` (`200 OK`, `no-cache`) and missing non-HTML assets still return real `404`.
- **Verifying shared Host singleton chunks:** Inspecting Host `index.html` vs. `/remoteEntry.js` confirmed Rollup emitted identical hashed ESM URLs for `auth`, `toast`, `api`, `ui`, and `bridge`, guaranteeing one browser module instance for `AuthContext` and `accessTokenMemory`.


---

## Slice 8 — Commissions Service & First Go + WebAssembly MFE (2026-12-24 – 2026-12-25)

### Quantitative Outcomes

| Repo | Role | Runtime | OCI Image | Coverage | Max File |
| --- | --- | --- | ---: | ---: | ---: |
| `rivendell-forge-commissions` | Commissions Service (`:8084`, Go + gRPC client + JetStream) | `distroless/static-debian12:nonroot` | **26.4 MB** | **80.1%** stmts | **273 LOC** |
| `rivendell-forge-mf-commerce` | Commerce MFE Remote (`/mf/commerce/*`, Go 1.27 + WASM) | `static-web-server:3.0.0-beta.6` (rootless) | **17.2 MB** | **97.3%** stmts | **305 LOC** |
| `rivendell-forge-web` | Host App Shell (`/commissions` `<ImperativeRemoteRoute>` + health dot) | `static-web-server:3.0.0-beta.6` (rootless) | **9.85 MB** | **95.93%** lines (23/23) | **262 LOC** |

### What Worked Really Well
- **Pure-Go core + thin `syscall/js` WASM adapter:** Keeping domain permissions, validation, REST client (`Transport` port DIP), state controller, `html/template` XSS-safe rendering, and event dispatch 100% platform-independent allowed native `go test -race` to achieve **97.3%** statement coverage in ~1s with zero browser or Node toolchain required in `rivendell-forge-mf-commerce`.
- **Zero-React `ForgeShellBridge` validation:** Slice 7's `<ImperativeRemoteMount>` + `authorizedFetch` worked on the first try with a non-React **Go + WebAssembly** remote — sharing the Host's single-flight `401` refresh lock, auth snapshot subscription, toasts, and TanStack Query invalidation (`["materials"]`, `["material-reservations"]`) without exposing tokens to WASM.
- **First live internal gRPC + distributed trace waterfall:** `rivendell-forge-commissions` (`otelgrpc`) calling `rivendell-forge-materials` (`GRPCTracingInterceptor` `:9093`) produced unified 7-span Tempo waterfalls (`gateway → commissions → materials gRPC → NATS → commissions`) on the first E2E boot.

### Pitfalls & Learnings
- **ESM rejection caching on retry:** Browser dynamic `import("/mf/commerce/entry.js")` caches a rejected module load (e.g., `502` when a remote container is down). Wrapping `<ImperativeRemoteMount>` in `<ImperativeRemoteRoute>` with a `?retry=<attempt>` cache-buster guarantees clicking **Retry Module** recovers cleanly once `mf-commerce` restarts.
- **Backdrop click propagation with delegated events:** When delegating `click` events on a container holding modals/drawers, a naive `target.closest("[data-action]")` walks past the dialog body into the backdrop's `close-modals` handler. Respecting `data-stop-propagation="true"` during the ancestor walk keeps modal/drawer clicks strictly scoped.
- **Content-hashed WASM assets + `no-cache` entrypoint:** Hashing `commerce-<hash>.wasm`, `commerce-<hash>.css`, and `wasm_exec-<hash>.js` into `dist/entry.js` (`no-cache`) lets `sws.toml` serve `.wasm` with `Content-Type: application/wasm` and `Cache-Control: public, max-age=31536000, immutable` while independent remote deploys take effect immediately.


---

## Slice 9 — Unified Rust Edge Gateway & Lean BFF (2026-12-25)

### Quantitative Outcomes

| Repo | Role | Runtime | OCI Image / RAM | Unit Tests | Coverage | Max File |
| --- | --- | --- | ---: | ---: | ---: | ---: |
| `rivendell-forge-gateway` | Unified Edge Gateway + Token-Handler BFF (`:8080`, Rust) | `distroless/static-debian12:nonroot` (static `musl`) | **7.58 MB** / **3.2 MB** | **19/19** | **86.74%** lines | **286 LOC** |
| `rivendell-forge-web` | Host App Shell (cookie BFF `/bff/auth/*` + `/bff/health`) | `static-web-server:3.0.0-beta.6` (rootless) | **9.85 MB** / **9.9 MB** | **19/19** | **96.67%** lines | **231 LOC** |

### What Worked Really Well
- **Ultra-lean Rust perimeter:** Replacing `caddy:2-alpine` (~47 MB image / ~30 MB RAM) with our static `musl` Rust Edge Gateway + BFF dropped the perimeter to **7.58 MB** on disk and **3.2 MB** RSS RAM while adding AES-256-GCM `HttpOnly` cookies, Defense-in-Depth Ed25519 JWKS verification, single-flight refresh, stateless CSRF, per-IP rate limiting, `/bff/health`, and pure-Rust OTel OTLP/HTTP root tracing.
- **Zero MFE remote rewrites:** Because `mf-inventory`, `mf-workforce`, and Go+WASM `mf-commerce` already route all API traffic through `forge_shell/api` and `ForgeShellBridge.authorizedFetch`, eliminating browser `sessionStorage` tokens required editing only the Host App Shell (`rivendell-forge-web`) — all 3 remotes worked unmodified.
- **Dual-client compatibility:** Browser sessions use `HttpOnly` AEAD cookies + `X-Forge-CSRF: 1` via `/bff/auth/*`, while Bruno & future Slice 13 Android clients continue using `Authorization: Bearer <jwt>` via `/v1/auth/*` with zero CSRF friction and real edge JWKS protection.

### Pitfalls & Learnings
- **Stateless cookie refresh straggler race:** In-flight single-flight locking alone isn't enough for stateless encrypted cookies — a parallel browser request arriving 100 ms after refresh completes (before `Set-Cookie` applies) still carries the old refresh token and trips `identity`'s reuse detector. Adding a 15-second rotated-token grace cache keyed by `SHA-256(old_refresh_token)` (evicted immediately on logout) eliminates false revocations cleanly.
- **Streaming reverse proxy with `reqwest`:** Disabling `reqwest`'s `gzip`/`brotli`/`deflate` features and streaming `bytes_stream()` via `Body::from_stream` preserves `static-web-server`'s `Content-Encoding` and streams large `.wasm` files with constant memory.
- **Axum 0.8 `ConnectInfo` extraction:** Optional `ConnectInfo<SocketAddr>` is extracted via `Option<Extension<ConnectInfo<SocketAddr>>>` (or `req.extensions().get::<ConnectInfo<SocketAddr>>()`), keeping both real TCP `into_make_service_with_connect_info` and `tower::ServiceExt::oneshot` unit tests working cleanly.



---

## Slice 10 — General Review, Refactoring & Quality Hardening (2026-12-25 – 2026-12-26)

### Quantitative Outcomes

| Repo | Stack | Coverage (Before → After) | Max Prod File (≤ 350) | Highlights |
| --- | --- | ---: | ---: | --- |
| `rivendell-forge-gateway` | Rust | `86.7%` → **87.7%** (35/35 tests) | **286 LOC** | Detached single-flight refresh, hard-capped rate limiter & right-to-left XFF, revoked JWKS fix, `Debug` secret redaction, fixed `CLIENT` span hierarchy |
| `rivendell-forge-smiths` | Rust | `81.0%` → **87.1%** (81/81 unit + 2/2 int) | **306 LOC** | Revoked JWKS fix + single-flight, outbox shutdown/short-circuit, consumer DIP traits, uniform JSON query 400s |
| `rivendell-forge-commissions` | Go | `80.1%` → **87.0%** (26 tests + int) | **286 LOC** | H4 shutdown order + `ReadHeaderTimeout`, DLQ `MaxDeliver+3` cushion/`NakWithDelay`/`Drain()`, read-only repos + `FOR UPDATE` + `ANY($1::uuid[])` N+1 batching, low-cardinality OTel `http.route`, ADR 0011 parity |
| `rivendell-forge-identity` | Go *(on hold)* | `83.7%` → **83.7%** (+ int) | **265 LOC** | Surgical security patch only: Argon2id dummy-hash login timing guard + `jwt.WithExpirationRequired()` & nil-claim guards + `go-cover-html` |
| `rivendell-forge-web` | React/TS | `96.7%` → **98.3%** (27/27 tests) | **235 LOC** | Upgraded `ModalShell` + retired `DrawerShell`, sticky sidebar + top-right `ServiceHealthPill` popover, editorial `/login`, extracted `src/api/bff.ts`, timer cleanup |
| `rivendell-forge-mf-inventory` | React/TS | `97.6%` → **97.7%** (6/6 tests) | **262 LOC** | Two-column `MaterialDetailModal` + `StockAdjustmentPanel`, dropped `"· Swift + gRPC"`, standalone dev CSRF parity |
| `rivendell-forge-mf-workforce` | React/TS | `96.2%` → **97.5%** (14/14 tests) | **231 LOC** *(was 337)* | SRP-split two-column `SmithDetailModal`, unmount timer cleanup in `IdentitiesPage`, standalone dev CSRF parity |
| `rivendell-forge-docs` | Tooling/Docs | `go-cover-html` 10/10 (`0.0%` delta) | **256 LOC** | Zero-dependency Go HTML coverage generator (`scripts/go-cover-html/`), ADR 0015/0016 consolidation, `bruno/gateway-v1/`, full doc/OpenAPI/infra sync |

### What Worked Really Well
- **Wave-based parallel multi-agent execution:** Splitting Slice 10 into four disciplined waves with disjoint repo/directory ownership (Wave 1 Rust, Wave 2 Go + coverage tool, Wave 3 shared contracts → 3 parallel frontend repos, Wave 4 hub docs + Bruno + sibling READMEs) delivered deep security/reliability fixes, UI consistency, and doc hygiene across 10 repos without merge collisions or regressions.
- **Architectural discipline paid off:** Zero hexagonal boundary violations and zero files exceeding the 350 LOC ceiling were found before refactoring even began, allowing Wave 1–3 effort to go straight into real concurrency, security, observability, and UX hardening rather than structural rescue.
- **Zero-dependency Go HTML coverage tool (`scripts/go-cover-html/`):** Matching `go tool cover -func` to `0.0%` delta with `-coverpkg` block merging gave Go repos clean, Vitest/`llvm-cov`-grade HTML coverage dashboards and per-file highlighted source views with zero third-party dependencies.
- **Live Tempo verification caught & proved exact fixes:** Inspecting the 8-span live `POST /v1/commissions/{commission_id}/approve` waterfall in Grafana Tempo confirmed both Wave 1's `gateway` `SPAN_KIND_CLIENT` parenting fix and Wave 2's low-cardinality `commissions` `http.route` span naming, with zero `/healthz`/`/readyz` noise.

### Pitfalls & Learnings
- **JetStream `MaxDeliver` vs. DLQ publish failures:** Calling `NakWithDelay` when `PublishDLQ` fails at `deliveries == MaxDeliver` still causes JetStream to exhaust the message unless the consumer is configured with a small `MaxDeliver` retry cushion (`cfg.MaxDeliver + 3`).
- **Compensating RPCs under client cancellation:** Compensating `ReleaseReservation` after a failed DB commit must detach from the inbound request context (`context.WithoutCancel(ctx)` + bounded timeout), otherwise a client disconnect leaks reserved scarce stock until TTL expiry.
- **Architectural consolidation before feature expansion (ADR 0015 & ADR 0016):** Freezing Swift (`materials` → Rust in Slice 12), putting Go `identity` on hold (→ Rust in Slice 13), and retiring Go+WASM CRUD (`mf-commerce` → React 19/TS in Slice 14) avoided sunk refactoring effort in Slice 10 and locked a crisp two-language backend + unified React MFE target for Slices 11–19.
- **React 19 `startTransition` + `React.lazy()` inside `useMemo`:** React Router v7 wraps `<NavLink>` transitions in `startTransition`. Creating `React.lazy(load)` inside `useMemo` causes an infinite Suspense retry loop when navigating between federated routes (the uncommitted suspended render drops the memoized value and instantiates a fresh uninitialized `lazy()` on every retry). Caching `React.lazy` wrappers per `(load, attempt)` in a module-level `WeakMap` and keying each `<RemoteRoute>` per route fixes it permanently.
- **Cross-MFE Tailwind CSS v4 cascade collisions:** Independently loaded MFE stylesheets emitting unlayered utilities (`@import "tailwindcss/utilities";`) or appending `@layer utilities` after the Host clobber earlier responsive `@media (min-width: ...)` rules with equal `(0,1,0)` specificity. Switching remote stylesheets to `@import "tailwindcss/utilities" layer(utilities);` and hoisting `@media` breakpoint/hover blocks into globally ordered cascade layers (`utilities < bp-sm .. bp-2xl < bp-hover`) via `contracts/mfe/mfe-css-layers.ts` eliminates load-order CSS regressions across all MFEs.
- **Need for real headless browser E2E (Playwright):** Unit/jsdom tests did not catch either the React 19 `startTransition` + Module Federation loop or the live multi-stylesheet CSS cascade collision; real headless Chrome verification caught both immediately.


---

## Slice 11 — Polyglot Mutation Testing & GitHub Project / Worktree Workflow (2026-12-27)

### Quantitative Outcomes Across All 6 Active Repositories

| Repo | Stack | Tool | Mutation Score (Baseline → Final) | Coverage (Before → After) | Timeouts | Max Modified File |
| --- | --- | --- | ---: | ---: | ---: | ---: |
| `rivendell-forge-gateway` | Rust | `cargo-mutants` | `79.9%` → **95.9%** (`189/197`) | `87.7%` → **90.0%** | **0** | **286 LOC** |
| `rivendell-forge-smiths` | Rust | `cargo-mutants` | `97.0%` → **100.0%** (`188/188`) | `87.1%` → **87.1%** | **0** | **306 LOC** |
| `rivendell-forge-commissions` | Go | `gremlins v0.10.2` | `78.1%` → **97.7%** (`343/351`) | `87.0%` → **87.6%** | **0** | **274 LOC** |
| `rivendell-forge-web` | React/TS | `StrykerJS 10.2.0` | `79.4%` → **93.2%** (`524/562`) | `98.3%` → **99.7%** | **0** | **265 LOC** |
| `rivendell-forge-mf-inventory` | React/TS | `StrykerJS 10.2.0` | `51.8%` → **98.2%** (`269/274`) | `97.7%` → **100.0%** | **0** | **242 LOC** |
| `rivendell-forge-mf-workforce` | React/TS | `StrykerJS 10.2.0` | `51.5%` → **95.5%** (`484/507`) | `97.5%` → **99.9%** | **0** | **343 LOC** |

*(Deferred by policy: `materials` → Slice 12 Rust rewrite, `identity` → Slice 13 Rust rewrite, `mf-commerce` → Slice 15 React rewrite.)*

### What Worked Really Well
- **Mutation testing exposed real test blind spots despite ~97–98% coverage:** `mf-inventory` (`97.7%` line coverage) and `mf-workforce` (`97.5%` line coverage) both started at **~51.5% mutation score** because existing smoke tests executed lines without asserting boundary conditions, error/toast messages, RBAC disablement, or request payloads. Targeted behavioral assertions lifted all 6 repos to **93.2%–100.0%** with zero production-code hacks.
- **Shared JSX attribute ignorer (`contracts/mfe/stryker-jsx-ignorer.mjs`):** Suppressing mutations exclusively on purely visual JSX attributes (`className`, `style`, SVG paths, `placeholder`) kept `StringLiteral` mutations fully active on RBAC roles, HTTP methods, CSRF headers, and API routes without noisy CSS-class false positives.
- **Uniform `>= 85%` gate & shared badge script (`scripts/update-mutation-badge.sh`):** One script parsed `cargo-mutants` (`outcomes.json`), `gremlins` (`gremlins-report.json`), and `StrykerJS` (`mutation.json`), enforcing an identical `>= 85%` floor across all three toolchains and updating every `README.md` badge automatically.
- **Centralized GitHub Project `#4` + isolated worktrees (`scripts/worktree.sh`) + Always PR:** Moving Waves 2–4 onto centralized monotonic `rivendell-forge-docs` tickets (`#1`–`#21`), `.worktrees/<short-repo>-<issue>` (with `.worktrees/rivendell-forge-docs` symlink preserving `../rivendell-forge-docs` Makefile paths), and cross-repo PR auto-closing (`Closes rojoherrero/rivendell-forge-docs#<N>`) enabled clean 3-way parallel Wave 3 execution while keeping every primary repo checkout spotless on `main`.

### Pitfalls & Learnings
- **Containerized StrykerJS worker contention creates false timeouts:** Default StrykerJS concurrency (`cores - 1` ≈ 19 workers inside `node:22-alpine`) starved Vitest workers, causing 21–99 false timeouts — and because StrykerJS counts `Timeout` as detected, those timeouts artificially inflated scores and hid real surviving mutants. Capping `concurrency: 4` (with `timeoutMS: 15000`, `timeoutFactor: 2`) dropped timeouts to **0** across all 3 frontend repos and produced honest, deterministic runs.
- **Genuine infinite-loop mutants in custom parsers (`smiths`):** Mutating a loop step/boundary in `src/config/duration.rs` created real infinite-loop timeouts; refactoring loop termination bounds eliminated every timeout (`0` timeouts across all 6 repos).
- **Tool exit-code nuances:** `cargo-mutants` exits `2` on *any* missed mutant (delegating the `>= 85%` threshold to `update-mutation-badge.sh --min-score 85` while failing immediately on build errors `exit != 0 && != 2`); `gremlins --diff` exits `20` when no scoped Go files changed and benefits from `--fail-on timed-out,errored,flaky`.
- **Keep `roadmap.md` slim once tickets exist:** Maintaining detailed checklists in both Git (`roadmap.md`/`plans/`) and GitHub Project `#4` creates drift; slimming `roadmap.md` into a 61-line architecture summary + milestone index linking directly to GitHub Epics keeps Git as architectural truth and Project `#4` as the live execution board.

---

## Slice 21 — Environment-Scoped Boot Modes (`--local` / `--prod`) & Selective Local Dev (2026-12-29)

### What Worked Really Well
- **ADR 0011's vault-agnostic contract paid off immediately:** Because all five backend services and `infra/postgres/init/01-init-schemas.sh` already supported both env vars and `*_FILE` secret paths with zero Vault SDKs, decoupling local development from OpenBao required **zero changes to Go, Rust, or Swift application binaries** — keeping frozen Swift `materials` completely untouched right before Slice 12.
- **Per-environment named volumes under one Compose project (`rivendell-forge`):** Splitting `postgres_data_local`/`nats_data_local` from `openbao_data`/`postgres_data_prod`/`nats_data_prod` eliminated Postgres role password drift when switching `./up.sh` ↔ `./up.sh --prod` without `--reset`, while preserving predictable container names and avoiding port collisions.
- **Gitignored `infra/.local-secrets/` (`0600`) for persistent local crypto keys:** Auto-generating `jwt_signing_private_key` (RFC 8410 Ed25519 PKCS#8 PEM) and `session_key` (32-byte AES-256-GCM) once on first local boot kept PEM blocks out of Git and `.env`, worked seamlessly with rootless Podman `keep-id:uid=65532`, and preserved browser sessions across `identity`/`gateway` restarts.
- **Centralized selective boot (`--deps-only` / `--service`) + parallel Wave 3–6 `make run-local`:** Keeping one Compose source of truth in `rivendell-forge-docs/infra/` avoided duplicating Postgres/NATS stacks across 5–8 repos while letting four parallel subagents wire and verify `make run-local` across `identity`, `smiths`, `commissions`, and `gateway` in minutes.

### Pitfalls & Learnings
- **Worktree relative `build.context` paths in `compose.yml`:** Running `./up.sh` (with builds) inside a docs worktree (`.worktrees/docs-31/infra/`) failed with `OSError: Dockerfile not found` because `../../rivendell-forge-*` resolved to `.worktrees/` instead of the workspace root. Parameterizing `context: ${FORGE_WORKSPACE_DIR:-../..}/rivendell-forge-*` with auto-detection in `up.sh` fixed builds from both `rivendell-forge-docs/infra/` and any `.worktrees/docs-*/infra/` worktree.
- **`podman-compose down` stderr noise across optional overlays/profiles:** Passing `compose.prod.yml` and `--profile observability` unconditionally to `podman-compose down` printed benign `no such container` errors to stderr when only the local stack (or `--deps-only`) had been started. Probing `podman container exists` for optional containers plus filtering benign `rivendell-forge_*` missing-container lines made `./down.sh` spotless across all modes.
- **Config invariants surface during native `make run-local`:** `identity/config/default.yaml` intentionally defaults `bootstrap.steward_email: ""` while validation rejects `BOOTSTRAP_STEWARD_PASSWORD` without an email; explicitly passing `BOOTSTRAP_STEWARD_EMAIL=elrond@rivendell.elf` in `make run-local` satisfied strict validation without weakening default config tests.
- **Avoid hardcoded calendar dates in JWT expiry tests:** `commissions`'s `jwks_bounds_test.go` hardcoded `2026-12-27` with a 24h TTL, causing a time-bomb failure two days later when `golang-jwt` checked wall-clock `time.Now()`. Anchoring synthetic clocks on `time.Now().UTC().Truncate(time.Second)` preserves nanosecond boundary determinism without date rot.

---

## Slice 12 — Rewrite `rivendell-forge-materials` in Rust & Retire Swift (2026-12-31)

### Quantitative Outcomes (`rivendell-forge-materials` Before → After)

| Metric | Legacy Swift 6 | New Rust (`axum` + `tonic` + `sqlx`) |
| --- | ---: | ---: |
| Unit tests | 51 tests (`0.11s`) | **87 tests** (`0.11s`) |
| Line coverage (`make coverage`) | `84.8%` | **92.2%** *(>= 85% gate)* |
| Mutation score (`make mutants`) | — *(unavailable)* | **91.7%** (`253/276`, **0** timeouts) |
| Live Postgres + NATS integration | `0.43s` | **0.33s** (`make test-integration`) |
| Final OCI image | Swift runtime (~hundreds of MB) | **10.8 MB** (`distroless/static-debian12:nonroot`, static `musl`) |
| Changes to sibling repos (`commissions`, `gateway`, `mf-inventory`, `web`) | — | **0** |

### What Worked Really Well
- **Strangler-style in-repo phased waves (`#24`–`#28`) kept `main` green on every PR:** Scaffolding the Rust crate, Protobuf/Tonic codegen, layered config, OTel, domain/app core, Postgres/NATS/background adapters, and Axum/Tonic entrypoints alongside the frozen Swift codebase meant the final cutover PR (`#28`) simply deleted Swift files, swapped `Containerfile`/`Makefile`, and flipped all Rust QA gates on in one clean step.
- **Contract-first parity meant zero regressions across 4 downstream/upstream consumers:** Because `openapi/materials-v1.yaml`, `proto/forge/materials/v1/{service,events}.proto`, `infra/config/materials.yaml`, and the `materials` Postgres schema were authoritative contracts, Go `commissions` → Rust `materials` gRPC `:9093`, Rust `gateway` → Rust `materials` REST `:8083`, `mf-inventory`, and OpenBao `secrets_materials` worked on the first full-stack boot with zero edits to sibling repos.
- **Idempotent `sqlx::migrate!` proved real-world zero-downtime schema compatibility:** Switching from `--prod` to default `--local` mode ran the new Rust binary against the existing Swift-created `postgres_data_local` volume; `CREATE TABLE IF NOT EXISTS` / `ADD COLUMN IF NOT EXISTS` migrations overlaid cleanly with zero errors and preserved all existing rows.
- **Pure-Rust OTel `0.33` unified cross-language traces end-to-end:** Live Grafana Tempo inspection confirmed seamless 8-span waterfalls crossing Rust `gateway` → Go `commissions` → Go `otelgrpc` → Rust `tonic` `materials :9093` → Rust Outbox `PRODUCER` → NATS JetStream → Go `commissions` `CONSUMER` (`forge.materials.v1.released`), plus 3-span `ReservationSweeper` expiry traces, 17 low-cardinality span names with `0` `/healthz`/`/readyz` noise, and correlated Loki OTLP + local JSONL logs.

### Pitfalls & Learnings
- **Verify live cross-service gRPC + async TTL expiry in full-stack E2E, not only isolated integration tests:** Exercising `check-materials`, `approve → start → complete`, `approve → cancel`, and `3s` TTL expiry → `FORGE_MATERIALS` → `commissions` `materials_expired` → re-approve `:v2` against real containers proved wire compatibility for every enum, timestamp, error code, and NATS header between Go and Rust.
- **Build-stage dummy `src/main.rs` + `src/lib.rs` caching in `Containerfile`:** Keeping a clean dependency-caching layer in the `musl` builder compiles incremental source edits fast while producing a **10.8 MB** static binary in `distroless/static-debian12:nonroot`, matching `smiths` and `gateway` and providing a clean blueprint for Slice 13 (`identity` in Rust).
