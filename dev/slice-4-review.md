# Review of Slice 4 Plan (`dev/slice-4-refactoring-plan.md`)

> **Reviewed:** 2026-12-14  
> **Status:** Resolved — interview decisions folded into [dev/slice-4-refactoring-plan.md](slice-4-refactoring-plan.md)  
> **Target document:** [dev/slice-4-refactoring-plan.md](slice-4-refactoring-plan.md)  
> **Cross-checked against:** [AGENTS.md](../AGENTS.md), [ADR 0006](../docs/adr/0006-go-service-stack-and-testing.md), [ADR 0007](../docs/adr/0007-rust-service-stack-and-testing.md), [ADR 0009](../docs/adr/0009-web-ui-and-gateway-baseline.md), [ADR 0010](../docs/adr/0010-swift-service-stack-and-testing.md), [dev/retrospectives.md](retrospectives.md), and current repository layouts.

---

## 1. Overall Assessment

The plan is **well-scoped, well-timed, and well-ordered**:
- Pausing before Slice 5 (`commissions`) avoids building new cross-service features on top of 600–835 LOC god-files (`MaterialsPage.tsx`, `MaterialsService.swift`, `handler.go`, `outbox.rs`).
- Prioritizing `web` → `materials` → `identity` → `smiths` tackles the worst nesting first and hardens `materials` right before `commissions` integrates with it over gRPC.
- Standardizing on a uniform `make coverage` command with HTML + LCOV outputs and generated-code exclusions matches the polyglot parity goal across repos.
- Focusing test additions on HTTP/gRPC/consumer adapters (rather than only `domain/`/`app/`) targets the highest-risk untested surface area.

---

## 2. Key Gaps & Recommended Refinements

### 2.1 Add Clear Quantitative Exit Criteria (and Separate Unit vs. DB-Adapter Coverage)
- **Gap:** The plan states *"~150–300 LOC max"* and *"substantially increase unit test coverage"*, without defining a concrete done bar per repo.
- **Nuance:** In Go (`identity`), Rust (`smiths`), and Swift (`materials`), raw SQL Postgres repos (`PostgresUnitOfWork`, `repositories.go`, `outbox.rs`) and `main` entrypoints are exercised by integration tests, not unit tests. A single whole-repo unit coverage percentage can look deceptively low (~50–60%) even when business logic and HTTP/gRPC adapters are at 85%+.
- **Suggestion:** Add explicit soft targets in Section 1/3, e.g.:
  - No non-test, non-generated source file > **350 LOC** (aiming for 150–300).
  - Unit coverage target of **≥ 80%** on `domain/`, `app/`, and non-DB adapters (`http`, `grpc`, `jwks`, `crypto`, `codec`, `web` components/hooks), while tracking overall repo unit coverage as a before/after delta.

### 2.2 Reconcile `make coverage` Artifact Paths & Format Conventions
- **Inconsistency in Section 3:**
  - Intro says every repo writes HTML + `lcov.info` into `coverage/`.
  - `identity` (Go) emits `coverage/coverage.out` (native Go coverprofile, not `lcov.info`).
  - `smiths` (Rust) writes `coverage/html/index.html` while the other three write `coverage/index.html`.
- **Suggestion:** Standardize the HTML entry path (or explicitly document `coverage/html/index.html` for `cargo-llvm-cov` vs. `coverage/index.html`) and note that Go emits `coverage/coverage.out` instead of `lcov.info`.

### 2.3 Guard Against Toolchain-Specific Pitfalls in `make coverage`
Each stack has a specific coverage gotcha worth noting upfront so Slice 4 doesn't burn time debugging tooling:
- **4.1 `web` (`@vitest/coverage-v8`):**
  - Pin `@vitest/coverage-v8` to the exact same major/minor version as `vitest` in `package.json` to avoid provider mismatch errors.
  - Remember `make install` inside rootless Podman uses `--network=host` (per Slice 1/3 retros) and updates `package-lock.json`.
  - Colocate new unit tests under `src/features/<domain>/*.test.tsx` instead of growing `src/App.test.tsx` (already ~10 KB).
- **4.2 `materials` (Swift 6 + `llvm-cov`):**
  - `llvm-cov` must match the LLVM version of the `swift` toolchain that generated `.profdata`; Fedora host `llvm-cov` can mismatch `swift-lang`, so verify host `llvm-cov` early or run `make coverage` in `docker.io/library/swift:6.3-noble` (matching ADR 0010).
  - Explicitly exclude `.build/` and `Tests/` in addition to `Gen/` (`--ignore-filename-regex='(\.build/|Tests/|/Gen/)'`), otherwise SwiftPM checkouts and test files skew the report.
  - **Missing high-value test targets:** Add `NatsJetStreamPublisher.swift` (custom pure-SwiftNIO wire-protocol `HPUB`/`PubAck` framing/parsing) and `JwksTokenVerifier.swift` (cache TTL + rate-limited refresh-on-signature-mismatch) to Section 3's test gaps.
- **4.3 `identity` (Go `coverprofile`):**
  - Pass `-coverpkg=./internal/...,./cmd/...` so packages without `*_test.go` are included in the denominator instead of inflating coverage.
  - When filtering out `sqlcgen/` and `internal/gen/` from `coverage/coverage.out`, preserve the first header line (`mode: atomic` when running with `-race`), otherwise `go tool cover` fails.
  - Explicitly include `internal/adapter/crypto` (Ed25519 JWT validation/expiry/tampering, JWKS export, Argon2id) alongside `auth_service` and HTTP handlers, and consider splitting `internal/app/service_test.go` (~23 KB) along `auth_service_test.go` / `identity_service_test.go`.
- **4.4 `smiths` (Rust `cargo-llvm-cov`):**
  - Document the one-time prerequisite (`rustup component add llvm-tools-preview` + `cargo install cargo-llvm-cov`) or containerized fallback, and pass `--ignore-filename-regex '(src/gen/|tests/)'` so generated Prost structs and `#[ignore]` integration files aren't counted.
  - **Promote JWKS refresh-on-signature-mismatch from optional bonus to required** in Slice 4.4 (bringing `smiths` to parity with `materials` and closing the Slice 3 Part 1 retro pain point), and explicitly note it as the single intentional behavioral hardening exception to "pure structural refactoring".

### 2.4 Refactoring Safety Order & Commit Discipline
- **Risk:** Several refactor targets (HTTP handlers in Go/Rust/Swift, gRPC adapter in Swift, React modals/drawers) currently have little or no unit test coverage. Splitting them *before* writing tests increases regression risk and produces harder-to-review diffs.
- **Suggestion:** Enforce a 3-step sequence (and commit rhythm) per repo:
  1. Add `make coverage` + `.gitignore`/`.containerignore` entries and record baseline metrics.
  2. Perform pure structural split (keeping integration tests green) — optionally adding thin characterization tests first for untested HTTP/UI entrypoints.
  3. Add expanded unit tests against the newly extracted modules and verify post-refactor coverage + lint/typecheck/integration gates.

### 2.5 Missing Checklist Verifications
Add three small items to Section 4's Execution Checklist:
1. **Container build sanity check:** Verify `Containerfile` builds (or a final `podman-compose up -d --build` smoke test) after refactoring—especially for `materials` (SwiftPM target scanning) and `web` (new `src/features/` imports), and confirm `coverage/` is excluded by `.containerignore`.
2. **Update per-repo `AGENTS.md` & `README.md`:** Update each service repo's `AGENTS.md` to document the new file/module layout and `make coverage` so Slice 5+ sessions follow the refactored structure instead of re-growing god-files.
3. **Optional docs hygiene in Wrap-up:** Refresh stale references in `rivendell-forge-docs` (`README.md` still omits Swift/`materials`/`web`; `AGENTS.md` line 30 and `dev/architecture-proposal.md` line 39 still mention `nats-io/nats.swift` instead of the pure SwiftNIO NATS producer locked in ADR 0010).
