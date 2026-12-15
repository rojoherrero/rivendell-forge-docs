# Icebox Note — Automated Code Quality Gates (Zero-Cost Options)

> **Date:** 2026-12-15  
> **Status:** On the Radar / Icebox (optional future exploration — not scheduled; may not be pursued)  
> **Constraint:** **$0 / free tooling only**, covering our 4-language polyglot stack (TypeScript/React, Go, Rust, Swift 6).

---

## 1. Existing Coverage Foundation (Ready for Ingestion)

Every service repository is being standardized on a uniform `make coverage` target that emits machine-readable profiles compatible with Sonar and CI dashboards:
- **`rivendell-forge-web` (TypeScript/React):** `coverage/lcov.info`
- **`rivendell-forge-materials` (Swift 6):** `coverage/lcov.info`
- **`rivendell-forge-identity` (Go):** `coverage/coverage.out`
- **`rivendell-forge-smiths` (Rust):** `coverage/lcov.info` *(Slice 4.4)*

---

## 2. Candidate Zero-Cost Strategies to Evaluate

### Option A — Native Local Linters + Free SonarCloud (GitHub Actions CI)
- **Cost:** $0 (unlimited on public GitHub repos; free up to 50k LOC on private repos).
- **Languages:** TypeScript, Go, **Swift**, and **Rust** (all 4).
- **Pros:** Unified dashboard (duplications, cognitive complexity, security hotspots, coverage trends, PR Quality Gates), zero local RAM/JVM overhead.
- **Cons:** Requires linking a free SonarCloud account to GitHub.

### Option B — 100% Native Zero-Server Linters + GitHub Actions CI
- **Cost:** $0 (no external accounts or servers).
- **Tooling per stack:**
  - **Go (`identity`):** `golangci-lint` (`staticcheck`, `errcheck`, `gosec`, `gocognit`, `revive`, `dupl`) + `govulncheck`
  - **Rust (`smiths`):** `cargo clippy --all-targets -- -D warnings` + `cargo fmt --check` + `cargo audit`
  - **TypeScript (`web`):** `eslint` + **`eslint-plugin-sonarjs`** (Sonar complexity & bug rules directly inside ESLint) + `tsc --noEmit`
  - **Swift (`materials`):** `swift-format lint` + strict concurrency warnings-as-errors
- **Pros:** Runs offline in seconds on every local build; SARIF exports integrate with GitHub Code Scanning on public repos.
- **Cons:** No single cross-repo web dashboard for historical tech-debt/duplication trends.

### Option C — Self-Hosted SonarQube Community Build (Podman Compose)
- **Cost:** $0 (`sonarqube:community`).
- **Pros:** 100% local, no cloud account.
- **Cons:** **Swift is paid-only** (Developer Edition+) in self-hosted SonarQube; container requires ~2–4 GB RAM (JVM + Elasticsearch + Postgres).

---

## 3. Open Questions for Future Decision
1. Keep repositories public on GitHub (unlocking free SonarCloud & GitHub Code Scanning) or keep everything strictly self-contained/local?
2. Which checks belong in fast local `make check` vs. GitHub Actions CI only?
3. When should informational coverage become hard fail thresholds (e.g., ≥ 80% on `domain/`/`app/`/adapters)?
