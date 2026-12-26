# Slice 10 — Cross-Repo Review, Refactoring & Quality Hardening Report

> **Date:** 2026-12-25
> **Scope:** All 8 active code repos (`identity`, `smiths`, `commissions`, `gateway`, `web`, `mf-inventory`, `mf-workforce`, `mf-commerce`) + central hub (`rivendell-forge-docs`).
> **Excluded from deep refactoring:** `rivendell-forge-materials` (Swift 6 — **frozen** per [ADR 0015](../docs/adr/0015-consolidate-backend-to-go-and-rust.md), scheduled for Rust/Go rewrite in **Slice 11**; contract & infra alignment verified clean).

---

## 1. Executive Summary & Cross-Repo Scorecard

Overall architectural discipline across the platform is **strong**:
- **Hexagonal Boundaries (ADR 0005 / ADR 0012):** **100% Clean** — `domain/` and `app/` across `identity`, `smiths`, `commissions`, `gateway`, and `mf-commerce` contain zero HTTP, SQL, NATS, gRPC, Protobuf, OTel SDK, or `syscall/js` imports.
- **350 LOC Ceiling:** **0 violations** across all hand-written non-test production files (only 3 files sit in the 300–350 watch band).
- **OCI Images, TLS & Browser Security:** All 4 active backend services ship non-root `distroless/static` binaries (zero CGO / zero OpenSSL); all 4 frontends run rootless Rust `static-web-server` v3 with zero `sessionStorage`/`localStorage` auth tokens; coverage badges match 100% across all 9 repos.

The review surfaced **4 High-severity** reliability/security issues (3 in Rust `gateway`/`smiths`, 1 in Go `commissions`), a clear set of **Medium** backend/frontend/UX/contract hardening tasks, and documentation/slice-number drift after Slices 7–9 & ADR 0015.

| Repository | Stack | Max Prod File (≤350) | Coverage | Hexagonal | Highest Severity | Key Themes |
| --- | --- | --- | --- | --- | --- | --- |
| `rivendell-forge-gateway` | Rust | 286 LOC | 86.7% | Clean | **High (3)** | Single-flight cancellation leak, XFF/rate-limit DoS, revoked JWKS fallback, `Debug` secret leak, OTel `CLIENT` span parent skew |
| `rivendell-forge-smiths` | Rust | 306 LOC | 81.0% | Clean | **High (1)** | Revoked JWKS fallback + throttling, outbox batch TX hold/shutdown, raw `Query` 400 error format |
| `rivendell-forge-commissions` | Go | 267 LOC | 80.1% | Clean | **High (1)** | Shutdown cancels relay/consumers before HTTP drain, DLQ fail `Term()`, N+1 SQL queries, ADR 0011 config & OTel route parity |
| `rivendell-forge-identity` | Go | 252 LOC | 83.7% | Clean | **Medium (2)** | Login Argon2id timing side-channel, JWT `exp` enforcement / nil-deref guard, SQL lock order, Go HTML coverage |
| `rivendell-forge-web` | React/TS | 245 LOC | 96.7% | Clean | **Medium (4)** | `ServiceHealthPill` placement + sticky sidebar, `ModalShell` upgrade + retire `DrawerShell`, `text-mithril-400`, stale docs |
| `rivendell-forge-mf-inventory` | React/TS | 262 LOC | 97.6% | Clean | **Medium (4)** | `MaterialDetailDrawer` → centered modal, dev stub CSRF parity, `text-mithril-400`, stale Caddy/`Swift + gRPC` labels |
| `rivendell-forge-mf-workforce` | React/TS | 337 LOC | 96.2% | Clean | **Medium (2)** | `SmithDetailDrawer` (337 LOC) → centered modal + SRP split, dev stub CSRF parity, `text-mithril-400` |
| `rivendell-forge-mf-commerce` | Go+WASM | 305 CSS / 289 Go | 97.3% | Clean | **Medium (2)** | Unserialized WASM goroutines (stale-refresh/double-click), Go HTML coverage summary, rename legacy `drawer` symbols |
| `rivendell-forge-docs` | Infra/Docs | N/A | N/A | N/A | **Medium (5)** | YAML config key drift (`ssl_mode`/`issuer`), `forge-shell-v1.d.ts` BFF JSDoc, `bruno/README.md` + `gateway-v1`, Slice 11–16 drift |
| `rivendell-forge-materials` | Swift 6 *(frozen)* | — | 84.8% | Frozen | **Low (doc only)** | Infra/contracts verified clean; minor Caddy ref in README + ADR 0015 note on Spec 004 |

---

## 2. High-Severity Findings (Fix First)

### H1. `rivendell-forge-gateway` — Single-flight refresh cancellation poisons `inflight` map + logout grace-cache replay
- **Location:** `src/app/session_manager.rs:64-90,108-112`, `src/app/bff_service.rs:84-97`
- **Issue:**
  1. If the leader HTTP request is cancelled/dropped while awaiting `self.identity.refresh(...)`, `guard.inflight.remove(&key)` never executes — leaving a dead `watch::Receiver` permanently in `inflight` (every subsequent request with that token fails with `401` and leaks memory forever).
  2. `grace` has no hard capacity limit.
  3. After rotation `old_rt -> new_rt`, `grace` keys by `sha256(old_rt)`, while `POST /bff/auth/logout` calls `sessions.evict(&new_rt)` — leaving `old_rt` valid in `grace` for up to 15s after logout.
- **Fix:** Spawn the upstream refresh on a detached `tokio::spawn` task (or RAII Drop guard) so cleanup always runs; enforce a hard cap on `grace`; evict by both key `sha256(token)` and `entry.tokens.refresh_token == token`.

### H2. `rivendell-forge-gateway` — Rate limiter unbounded map + O(N) mutex DoS & spoofable `X-Forwarded-For`
- **Location:** `src/adapter/ratelimit/mod.rs:43-45`, `src/adapter/http/handlers.rs:272-282`
- **Issue:**
  1. When `buckets.len() > MAX_TRACKED_KEYS` (10,000), `retain` only drops entries idle ≥ 10m and still inserts new keys — allowing unbounded memory growth and an O(N) scan under a `std::sync::Mutex` on every auth request.
  2. When `trust_proxy_headers: true`, `resolve_client_ip` takes `s.split(',').next()` (the **leftmost**, client-spoofable IP) rather than the proxy-appended rightmost IP.
- **Fix:** Enforce a hard cap on `buckets` (evict oldest `last_refill` entries or overflow-bucket when full); parse `X-Forwarded-For` from the right (`rsplit(',')` for configured trusted proxy hops) falling back to peer IP.

### H3. `rivendell-forge-smiths` & `rivendell-forge-gateway` — JWKS cache accepts revoked `kid` after successful TTL refresh + lacks single-flight
- **Location:** `smiths/src/adapter/jwks/cache.rs:139-175`, `gateway/src/adapter/jwks/cache.rs:140-171`
- **Issue:** After a **successful** TTL refresh returning a fresh JWKS document without `kid`, both caches run `guard.keys.get(kid).cloned().or(Some(key))` — silently accepting a revoked/rotated-out key. Neither serializes concurrent refreshes (`tokio::sync::Mutex<()>`) or throttles repeated failed refreshes (`last_attempt`).
- **Fix:** Return `guard.keys.get(kid).cloned()` on successful refresh (only fall back to `Some(key)` on `Err`); add a refresh mutex with double-checked re-read and `last_attempt` throttling.

### H4. `rivendell-forge-commissions` — Shutdown cancels relay & NATS consumers before HTTP drains + missing `ReadHeaderTimeout`
- **Location:** `cmd/commissions/main.go:188-221`
- **Issue:** `relay.Run(ctx)` and both NATS consumers share the signal `ctx` directly, cancelling immediately on `SIGTERM` before `httpServer.Shutdown(shutCtx)` finishes draining in-flight requests (and its error is discarded). `stdhttp.Server` omits `ReadHeaderTimeout` (Slowloris protection; `identity` sets `5s`).
- **Fix:** Use a dedicated `bgCtx, cancelBg` for background workers, drain `httpServer.Shutdown(shutCtx)` first (logging any error), then `cancelBg()` + `wg.Wait()`; add `server.read_header_timeout: 5s` to config and `stdhttp.Server`.

---

## 3. Medium-Severity Findings by Track

### Track A — Backend Hardening (`gateway`, `smiths`, `commissions`, `identity`)

| Repo | Finding | Location | Action |
| --- | --- | --- | --- |
| `gateway` | `AppConfig` derived `Debug` prints raw `session_key` bytes | `src/config/schema.rs:8,22` | Implement custom `Debug`/`Display` outputting `"[REDACTED]"` |
| `gateway` | W3C `traceparent` injected *before* entering outbound `CLIENT` spans; `http.client.proxy` omits status/error attrs | `src/adapter/proxy/mod.rs:116-125`, `src/adapter/identity/mod.rs:51-205` | Move `inject_current_http_headers` inside `.instrument(span)` `async` blocks; record status & error attributes |
| `gateway` | `POST /bff/auth/login` runs `Json` extractor before rate-limit, CSRF & uniform `ApiError` JSON | `src/adapter/http/handlers.rs:53-66` | Accept `Result<Json<LoginRequest>, JsonRejection>` after rate-limit & CSRF checks |
| `gateway` | ADR 0011 & lifecycle gaps (`--healthcheck` ignores YAML, ignores `PORT`, `shutdown_timeout` unused, incomplete validation) | `src/main.rs:96-124`, `src/config/loader.rs:81,173-211` | Add `load_healthcheck_port()`, honor `PORT`, enforce `shutdown_timeout`, complete duration/sampler validation |
| `gateway` | `forge_session` cookie forwarded to static `Web`/`Mf*` upstreams; dynamic `Connection:` hop-by-hop headers not stripped | `src/domain/policy.rs:31-38,74-82`, `src/adapter/proxy/mod.rs:97-105,159-173` | Strip `forge_session` (or all cookies) on `Web`/`Mf*` routes; strip headers named in `Connection:` |
| `smiths` | Outbox relay holds PG TX across full 50-row batch & ignores shutdown mid-batch | `src/adapter/postgres/outbox/relay.rs:118-132`, `store.rs:84-110` | Check `shutdown_rx` per record and short-circuit remaining batch publishes on transport/timeout failure |
| `smiths` | `GET /v1/smiths` raw `Query<T>` returns plaintext 400 instead of uniform `ApiError` JSON | `src/adapter/http/handlers.rs:45` | Use `Result<Query<ListSmithsQuery>, QueryRejection>` |
| `commissions` | Poison messages permanently `Term()`d when `PublishDLQ` fails; `cc.Stop()` instead of `cc.Drain()` & ignores `cc.Closed()` | `internal/adapter/nats/consumer.go:78-91,159-166` | `NakWithDelay` on DLQ publish failure; use `cc.Drain()` + `select` on `ctx.Done()` & `cc.Closed()` |
| `commissions` | Unlogged 500 internal errors & raw internal error leaked on `/readyz` | `internal/adapter/http/middleware.go:98-115`, `handlers_read.go:19-25` | Log 500s via `*Server.writeDomainError`; log & return generic message on `/readyz` |
| `commissions` | Double N+1 SQL queries (up to 202 queries on `ListCommissions`) & write transactions on reads | `internal/adapter/postgres/commissions_repo.go:154-160`, `internal/app/commission_service.go:93-175` | Batch `ListCommissionMaterialsByCommissionIDs` & `ListSmithProjectionsByIDs` (`ANY($1::uuid[])`); read-only repo port for reads |
| `commissions` | Compensating `ReleaseReservation` uses cancelled `ctx`; patron cancel TOCTOU; missing `FOR UPDATE` on state mutations | `internal/app/commission_approve.go:162-167`, `commission_lifecycle.go:108,223-228` | Use `context.WithoutCancel(ctx)` + timeout on compensating release; re-check patron cancel guard; add `FOR UPDATE` query |
| `commissions` | ADR 0011 config parity (`sslmode` vs `ssl_mode`, `SERVER_PORT` vs `PORT`, validation gaps, missing `Config.String()`, `--healthcheck` `/readyz`) | `config/default.yaml`, `internal/config/*`, `cmd/commissions/healthcheck.go` | Standardize to `ssl_mode` + `PORT`, complete `validate.go` & `Config.String()`, align `--healthcheck` |
| `commissions` | Unbounded OTel HTTP span-name cardinality (UUIDs in span name; missing `http.route` & `forge.request_id`) | `internal/adapter/http/tracing.go:25-39` | Mirror `identity/internal/adapter/http/tracing.go` (`span.SetName(req.Pattern)`, `http.route`, `forge.request_id`) |
| `identity` | Login timing side-channel (skips Argon2id when email not found) | `internal/app/auth_service.go:67-80` | Precompute dummy Argon2id hash on init and run `Verify` on `ErrNotFound` |
| `identity` | Missing `jwt.WithExpirationRequired()` & nil-deref risk on `iat`/`exp` | `internal/adapter/crypto/jwt.go:177-204` | Pass `jwt.WithExpirationRequired()` and nil-guard `IssuedAt`/`ExpiresAt` |

### Track B — UI/UX Consistency & Frontend/MFE Hardening (`web`, `mf-inventory`, `mf-workforce`, `mf-commerce`)

1. **Centered Detail Modals & Retire `DrawerShell` (Explicit Slice 10 Goal):**
   - Only **2** production drawers exist across the entire platform: `rivendell-forge-mf-inventory/src/features/materials/MaterialDetailDrawer.tsx` (258 LOC) and `rivendell-forge-mf-workforce/src/features/smiths/SmithDetailDrawer.tsx` (337 LOC).
   - Upgrade `rivendell-forge-web/src/components/ModalShell.tsx` with `size?: "md" | "lg" | "detail"` (`max-w-4xl` matching `mf-commerce`'s 940px modal), `titleAdornment?: ReactNode`, `max-h-[90vh]` scrollable body, Escape-key and backdrop-click dismissal.
   - Remove `DrawerShell` from `rivendell-forge-web`, `forge_shell/ui`, `contracts/mfe/forge-shell-v1.d.ts`, and remote stubs/mocks once both remotes migrate.
   - Convert `MaterialDetailDrawer` → `MaterialDetailModal` (2-column grid `1.35fr / 1fr`) and `SmithDetailDrawer` → `SmithDetailModal` (2-column grid + split `SmithAvailabilityPanel` / `SmithProfileForm` to drop well below 350 LOC).
   - Rename legacy `drawer` identifiers in `rivendell-forge-mf-commerce` (`render_drawer.go`, `DrawerDraft`, `OpenDrawer`, `close-drawer`, unused `flex-end`) to `detail`.
2. **Reposition `ServiceHealthPill` in `rivendell-forge-web/src/components/Layout.tsx` (Explicit Slice 10 Goal):**
   - **Root cause:** `<aside>` lacks `md:sticky md:top-0 md:h-screen`, stretching on tall pages and stacking awkwardly mid-page on narrower viewports. Also hardcodes `"Materials (Swift)"` (`L28`).
   - **Recommended layout (Option A):** Make `<aside>` sticky (`md:sticky md:top-0 md:h-screen`) for nav + user card only, and move service health into a compact top-right status pill/button inside `<main>` (e.g., `● Services 4/4` opening a lightweight popover with `Identity`, `Smiths`, `Materials`, `Commissions` — no language suffixes).
   - **Alternative (Option B):** Sticky `<aside>` with a collapsed 1-line footer pill (`Services · 4/4` + 4 dots) expanding on click.
   - Also drop `"· Swift + gRPC"` from `mf-inventory/src/pages/MaterialsPage.tsx:145`.
3. **Undefined Tailwind v4 Token (`text-mithril-400`):**
   - `twilight-forge-theme.css` defines `mithril-{50,100,300,500}`, not `400`. Fix all 8 occurrences across `web`, `mf-inventory`, and `mf-workforce` (use `text-mithril-300` or define `--color-mithril-400`).
4. **Standalone Dev Harness BFF/CSRF Parity (`mf-inventory` & `mf-workforce`):**
   - `src/dev/shellStubs.tsx` in both React remotes omits `credentials: "same-origin"` and `X-Forge-CSRF: 1` (causing `403 csrf_rejected` on standalone `make dev` mutations against `:8080`). Mirror Host CSRF middleware.
5. **WASM Concurrency Guard (`mf-commerce`):**
   - `internal/wasm/dom.go:53-143` spawns unserialized goroutines mutating shared `*ui.State`. Add a request generation ID in `Controller` (discard stale `Refresh` responses) and guard in-flight mutations against double-click races.

### Track C — Readable Go HTML Coverage Reports (Explicit Slice 10 Goal)
- Add a lightweight zero-dependency Go HTML summary report generator script in `rivendell-forge-docs/scripts/` parsing `coverage/coverage.out` to produce a clean `coverage/index.html` (overall + per-package + per-file table with coverage bars and source drill-down links, matching Vitest & `llvm-cov`), wired into `make coverage` across:
  - `rivendell-forge-identity`
  - `rivendell-forge-commissions`
  - `rivendell-forge-mf-commerce`
- Keep `coverage/coverage.out` and `update-coverage-badge.sh` 100% compatible.

### Track D — Contracts, Infra & Documentation Drift (`rivendell-forge-docs` + Sibling Repos)
- **YAML Config Standardization:** Align `commissions` (`database.ssl_mode`, `auth.issuer`/`audience`, `PORT`) and `gateway` (`auth.issuer`/`audience`, `PORT`) with `infra/config/*.yaml` and ADR 0011.
- **`contracts/mfe/forge-shell-v1.d.ts` & `README.md`:** Update `authorizedFetch` JSDoc for Slice 9 BFF cookies/CSRF, add `deactivated_at?: string | null` to `AuthUser`, add `ModalShellProps` enhancements + remove `DrawerShell`, document `forge_shell/bridge`, and sync remotes via `make gen-contracts`.
- **Bruno & OpenAPI:** Rewrite `bruno/README.md` (remove hardcoded `/home/serohe/...` paths, use `./up.sh --reset`, cover all services), add `bruno/gateway-v1/`, fix `bruno/commissions-v1` fresh-stack `smithId` prerequisite, update stale Caddy server labels in `openapi/{materials,commissions}-v1.yaml` and add `:8080` server entry to `openapi/{identity,smiths}-v1.yaml`.
- **Infra & Doc Drift:**
  - Fix `rivendell-forge-docs/README.md:62` (only `BOOTSTRAP_STEWARD_PASSWORD` comes from `infra/.env`; email/name live in `infra/config/identity.yaml`) and repo tree (remove Caddy, add `contracts/` & `scripts/`).
  - Fix `rivendell-forge-docs/AGENTS.md` (`infra/compose.test.yml`, `contracts/mfe/`, remove stale premature-infra note).
  - Update `infra/.env.example` (`COMMISSIONS_DB_USER`), `infra/postgres/README.md` (`commissions_user`), `infra/README.md` (replace Caddy, 6 tmpfs volumes, fix `k8s-file` vs JSONL log list), `infra/compose.yml:141` comment, and `infra/openbao/init.sh:199` comment.
  - Align post-ADR-0015 Slice 11–16 numbers across `specs/{007,008,009}*.md`, `dev/{roadmap,local-mocking-options,bff-tls-and-performance-notes}.md`, and sibling `README.md`s (`gateway`, `mf-inventory`, `mf-commerce`).
  - Refresh stale Caddy / pre-BFF / SWS v3 / layout docs in sibling `README.md` & `AGENTS.md` (`web`, `mf-inventory`, `mf-commerce`, `commissions`, `smiths`, `identity`, `materials`) and add Slice 9 / ADR 0014–0015 amendment headers to ADR 0009 & Specs 001/003/004/006/007/008.

---

## 4. Low-Severity Cleanup Backlog (Opportunistic During Refactoring)

- **`identity`:** `ORDER BY i.id ASC` in `ListActiveStewardIDsForUpdate`; per-batch outbox timeout/short-circuit; `argon2.Verify` parameter guards; case-insensitive Bearer parsing & bounded `X-Request-Id`; suppress `INFO` request logs on `/healthz`/`/readyz`; expand `handleMe` tests.
- **`smiths`:** `display_name` char-count vs byte-len (`model.rs:238`); group `handle_created` args into `EventExecContext` (drop `#[allow(clippy::too_many_arguments)]`); log `Nak`/`Term` ack errors; move `tower` to `[dev-dependencies]`; fix `otlp_logs.rs` `aspire-dashboard` comment.
- **`gateway`:** Move `tower` to `[dev-dependencies]`; remove dead `tower_http` filter in `schema.rs:122`; single-lock `DailyFileWriter`; distinguish client disconnect vs `413` on body read; optional `UpstreamProxy` trait for DIP; expand security edge-case unit tests.
- **`commissions`:** Single-flight + `io.LimitReader` on JWKS fetch; reject trailing JSON tokens; `RuneCountInString` & `int64` overflow checks; sealed `DomainEvent` interface on `OutboxWriter`; prune unused `internal/gen/proto/forge/identity/v1/`; expand `postgres` (68.1%), `PullConsumer`, `config.validate`, and `MultiHandler.WithGroup` tests.
- **`web` / `mf-*`:** Extract Host-only BFF calls from `web/src/api/client.ts` into `src/api/bff.ts` and delete dead `identityClient`/`IdentityListResponse`; extract `ServiceHealthPill` component; clear `setTimeout` on unmount (`web/ToastContext.tsx`, `mf-workforce/IdentitiesPage.tsx`); deduplicate `mf-commerce` `LoadInitial`/`Refresh` into `fetchSnapshot(ctx)` and drop unused `_ context.Context` on `runDrawerMutation`; add `dev` to `web/.containerignore`.

---

## 5. Proposed Slice 10 Execution Waves

1. **Wave 1 — Rust Security & Reliability Hardening (`rivendell-forge-gateway` + `rivendell-forge-smiths`) *(Complete)*:** Fixed H1, H2, H3, `Debug` secret redaction, OTel `CLIENT` span hierarchy, `POST /bff/auth/login` & `GET /v1/smiths` extractors, ADR 0011 parity, cookie/hop-by-hop stripping, outbox shutdown, consumer DIP traits, and raised coverage above the ≥ 85% floor (`gateway` 87.7%, `smiths` 87.1%).
2. **Wave 2 — Go Backend Hardening (`rivendell-forge-commissions` + Surgical Security Patch on `rivendell-forge-identity`) + Readable Go HTML Coverage *(Complete)*:** Built multi-file zero-dependency Go stdlib HTML coverage generator in `rivendell-forge-docs/scripts/go-cover-html/` (`10/10` test groups green, exact 0.0% match vs `go tool cover -func`, summary `index.html` + per-file source pages) and updated `infra/config/commissions.yaml` (`ssl_mode`); hardened `commissions` (H4 shutdown order + `ReadHeaderTimeout`, NATS DLQ `MaxDeliver+3` cushion / `NakWithDelay` / `Drain()`, read-only repo ports + `FOR UPDATE` + `ANY($1::uuid[])` N+1 batching, compensating release `WithoutCancel` + patron cancel TOCTOU + post-gRPC reconciliation logs, HTTP/OTel/ADR 0011 parity, JWKS single-flight, rune/overflow guards, sealed `DomainEvent`, pruned unused `identity/v1` proto, **87.0%** coverage, max file **286 LOC**, integration tests & OCI image green); applied surgical security patch to on-hold `identity` (Argon2id dummy-hash timing guard + `jwt.WithExpirationRequired()` & nil-claim guards + `go-cover-html` Makefile hook, **83.7%** coverage, integration tests & OCI image green).
3. **Wave 3 — UI/UX Consistency & Frontend/MFE Hardening (`contracts/mfe/`, `web`, `mf-inventory`, `mf-workforce`) *(Complete)*:** Added `--color-mithril-400`, upgraded `ModalShellProps`, removed `DrawerShell`, and updated `AuthUser`/BFF JSDoc in `contracts/mfe/`; upgraded `ModalShell` + retired `DrawerShell` in `rivendell-forge-web` (**98.3%** lines, 27/27 tests, max 235 LOC), moved service health to top-right `ServiceHealthPill` popover + sticky sidebar, polished editorial `/login`, extracted `src/api/bff.ts`, and cleared toast timers; migrated `mf-inventory` (`MaterialDetailModal`, dropped `"· Swift + gRPC"`, CSRF stubs, **97.74%** lines, 6/6 tests, max 262 LOC) and `mf-workforce` (`SmithDetailModal` + SRP split, unmount timer cleanup, CSRF stubs, **97.48%** lines, 14/14 tests, max 231 LOC). *(Frozen Go+WASM `mf-commerce` intentionally skipped per ADR 0016 pending Slice 14 React rewrite.)*
4. **Wave 4 — Docs, Infra, Bruno & Full-Stack E2E Verification (`rivendell-forge-docs` + sibling READMEs) *(Complete)*:** Synced coverage badges, hub `README.md`/`AGENTS.md`, `infra/`, `openapi/`, ADR/Spec amendment banners, forward-looking slice numbers, sibling READMEs, and `bruno/` (`bruno/README.md`, new `bruno/gateway-v1/`, self-contained `bruno/commissions-v1/`); verified full live `infra/up.sh --observability --reset` E2E + unified 8-span Tempo trace (`gateway SERVER → gateway CLIENT → commissions SERVER [POST /v1/commissions/{commission_id}/approve] → materials gRPC + outbox PRODUCER`, 0 `/healthz`/`/readyz` spans) and clean default no-op restart (`infra/up.sh --no-build`).
