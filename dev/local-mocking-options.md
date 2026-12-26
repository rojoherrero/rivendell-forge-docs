# Local Mocking Options for Focused Development

> **Status:** Icebox / Future Work (Logged 2026-12-19; tracked in [dev/roadmap.md](roadmap.md))  
> **Context:** As **The Forge of Rivendell** grows from 3 backend services + 1 web app to 7+ polyglot services (Go, Rust, Swift 6, React/MFEs), booting and rebuilding the entire stack during day-to-day development becomes slow and resource-heavy. This document captures practical mocking patterns and compares **Prism**, **GripMock**, and **Microcks** against our architecture (`openapi/*.yaml`, Buf `proto/`, NATS JetStream, Ed25519 JWKS, and low-RAM / non-JVM goals from [ADR 0001](../docs/adr/0001-tech-stack-and-messaging.md)).

---

## 1. Guiding Principle: Avoid Mock Drift

Building and maintaining a hand-written mock binary for every microservice doubles the codebase and introduces **mock drift** (where mocks pass while real integrations break). Instead, mock at the **narrowest contract boundary** that unblocks the slow part of your workflow.

---

## 2. Three Architectural Patterns

### Pattern A — Frontend-Only Dev: **MSW (Mock Service Worker)**
- Add an opt-in `VITE_MOCK_API=true` mode inside `rivendell-forge-web` (and future `rivendell-forge-portal` / microfrontends).
- Type MSW request/response handlers directly against our existing `openapi-typescript` generated types.
- **Pros:** Zero containers needed (no Podman, Postgres, NATS, OpenBao, or Edge Gateway); instant Vite HMR; stateful in-browser fixtures; TypeScript catches contract drift immediately when `openapi/*.yaml` changes.
- **Best for:** UI work, role-aware views, error/loading states, and Slice 7 microfrontends.

### Pattern B — Single-Service Backend Dev: **Contract-Driven Mocks + Compose `--profile mock`**
- When working on one backend service (e.g., `commissions` calling `materials` over internal gRPC `:9093`), real Postgres + NATS are already tiny (~50 MB RAM, ~1s boot) and `make test-integration` already runs isolated against ephemeral `compose.test.yml`.
- What slows you down is building/running *sibling* services (especially Rust `musl` or Swift 6 images).
- Use contract-driven mock servers generated directly from `rivendell-forge-docs/openapi/*.yaml` and `proto/` behind an opt-in `compose.yml` `--profile mock`.
- **Note:** `infra/up.sh` already supports starting subsets without rebuilding untouched images (e.g., `./up.sh --no-build identity smiths`).

### Pattern C — In-Memory `--mock` Mode Inside Each Service *(Not Recommended)*
- Although every service follows Pragmatic Hexagonal Architecture ([ADR 0005](../docs/adr/0005-service-internal-architecture.md)) and already has unit-test fakes, promoting test fakes into a runnable `--mock` server requires maintaining pagination, filtering, auth, and side effects in *two* implementations per language (Go, Rust, Swift)—and still requires compiling/running each runtime.

---

## 3. Contract-Driven Tool Comparison: Prism vs. GripMock vs. Microcks

| Dimension | **Prism** (`stoplight/prism`) | **GripMock** (`bavix/gripmock`) | **Microcks** (`quay.io/microcks/microcks-uber`) |
| --- | --- | --- | --- |
| **Protocols** | **REST / OpenAPI v2 & v3** only | **gRPC** only | **REST (OpenAPI) + gRPC (`.proto`) + Async (AsyncAPI → NATS)** |
| **Runtime & RAM** | Node.js (~50–80 MB) | Go static binary (~15–30 MB) | JVM/Spring Boot (~400 MB–1 GB) or GraalVM `-native` (~100–200 MB) |
| **Required Inputs** | Existing `openapi/*.yaml` | `.proto` (or `buf` descriptor) + small JSON/YAML stubs | OpenAPI + `.proto` + explicit examples (+ `asyncapi.yaml` for NATS) |
| **Dynamic Generation** | Yes (`-d` Faker from JSON Schema — zero stub files) | Templates & Faker inside stub definitions | Needs explicit examples in specs/artifacts (won't invent from bare schema) |
| **Stateful Behavior** | Stateless | Supports stateful stubs & sequential responses | Dispatcher rules (headers/params/scripts), mostly stateless |
| **Contract Validation** | Built-in request validation + `prism proxy` drift detection | Schema-validated Protobuf wire format + runtime admin API (`:4771`) | Built-in automated conformance/contract test runner + Web UI |
| **Best Fit in Rivendell** | Zero-effort REST mocks + live OpenAPI proxy check | Mocking internal gRPC (`materials :9093`) when building `commissions` | All-in-one CNCF mock + contract-testing showcase with Web UI |

---

### Deep Dive: Stoplight Prism (REST / OpenAPI)
- **How it works:** Point it directly at `openapi/smiths-v1.yaml` or `openapi/materials-v1.yaml` and it exposes all routes immediately.
- **Modes:**
  - **Static (default):** Serves `example` / `examples` declared in the OpenAPI spec.
  - **Dynamic (`-d`):** Auto-generates realistic JSON matching schema types (`uuid`, `email`, enums, arrays) with zero manual stubs.
  - **Validation Proxy (`prism proxy`):** Sits in front of a real running service and flags any drift between live HTTP responses and `openapi/*.yaml`.
- **Trade-offs:** One Prism process serves one OpenAPI file (mocking 3 REST services = 3 small containers or a merged spec). Stateless—`POST` writes do not mutate subsequent `GET` calls.

### Deep Dive: Bavix GripMock (gRPC / Protobuf)
- **How it works:** Lightweight Go binary that loads `.proto` files (or a compiled `buf build -o descriptor.bin` FileDescriptorSet) plus a directory of YAML/JSON stub mappings.
- **Strengths:**
  - Supports unary and streaming RPCs, gRPC metadata matching (`x-request-id`, `authorization`), regex/contains matchers, dynamic templates, and **stateful stubs** (e.g., first `ReserveMaterials` succeeds, second returns `RESOURCE_EXHAUSTED`).
  - Exposes a REST admin API (`:4771`) so scripts or integration tests can load/reset stubs dynamically at runtime.
- **Rivendell fit:** Ideal starting in **Slice 8 (`commissions`)**, where `commissions` calls `materials` synchronously over internal gRPC (`:9093`)—you won't need to build or run the Swift 6 `materials` container just to work on `commissions`.

### Deep Dive: Microcks (Multi-Protocol Hub + Contract Testing)
- **How it works:** CNCF Sandbox platform built for polyglot microservice architectures. Its all-in-one `microcks-uber` container (no external MongoDB required) ingests OpenAPI, `.proto`, and AsyncAPI specs into a single server + Web UI.
- **Strengths:**
  - **One tool for REST, gRPC (`:9090`), and Async/NATS** (when paired with AsyncAPI definitions).
  - **Contract testing:** Can execute conformance test suites against your real running services to verify adherence to `openapi/*.yaml` and `.proto`.
  - **Web UI** for browsing services, examples, and dispatching rules.
- **Trade-offs:**
  - **Heavier footprint:** Standard JVM image uses ~400 MB–1 GB RAM (the GraalVM `-native` variant drops this to ~100–200 MB, though verify gRPC/async feature parity per release).
  - **Example overhead:** Requires explicit `examples` in OpenAPI specs and companion example/Postman metadata for gRPC responses.
  - **Async requires AsyncAPI:** Our async events are currently pure Buf `.proto` files without `asyncapi.yaml` wrappers.

---

## 4. Rivendell-Specific Auth Catch (`identity` JWT / JWKS)

None of **Prism**, **GripMock**, or **Microcks** will cryptographically sign real Ed25519 JWTs for `POST /v1/auth/login` paired with a live `GET /.well-known/jwks.json`.

Because `rivendell-forge-identity` (Go) is already tiny (~15 MB distroless image, ~10 MB RAM, ~1s startup):
- **For backend dev:** Keep real `identity` running (or add a tiny optional `dev-auth` JWKS stub later only if you want to skip OpenBao/Postgres completely).
- **For frontend-only dev:** Let **MSW** mock `/v1/auth/*` directly in the browser with zero containers.

---

## 5. Recommended Hybrid Strategy

1. **Now (Zero-effort immediate win):** Use selective startup with `infra/up.sh --no-build <services>` when you only need a subset of the stack.
2. **When doing heavy UI / MFE work (Slice 7 MFEs / Slice 16 `portal`):** Add **MSW (`VITE_MOCK_API=true`)** in `rivendell-forge-web` / `rivendell-forge-portal` for instant zero-container frontend development.
3. **When cross-service gRPC starts (Slice 8 `commissions` → `materials :9093`):**
   - **Lightweight / low-RAM choice:** Add a `compose.yml` `--profile mock` combining **GripMock** (for gRPC stubs from `proto/`) + **Prism** (for REST mocks / OpenAPI validation proxy).
   - **All-in-one CNCF learning/showcase choice:** Evaluate **Microcks (`microcks-uber:latest-native`)** if you want a single Web UI + automated contract testing across REST & gRPC.
