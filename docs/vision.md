# Domain Vision: The Forge of Rivendell

> **Status:** Active — evolves incrementally slice by slice.

## Premise

The Forge of Rivendell crafts and reforges legendary arms, armor, and artifacts for allies across Middle-earth. Managing the forge requires coordinating skilled artisans, controlling who has authority to approve work or access rare stores, tracking scarce materials, and guiding commissions through multi-stage crafting.

## Ubiquitous Language

| Term | Meaning |
| --- | --- |
| **Identity** | An authenticated account with credentials and RBAC role(s), uniquely identified by `identity_id`. |
| **Smith** | A forge worker whose profile (specialties, forge rank, availability, active assignments) is linked to an `identity_id`. |
| **Commission** | A patron's request to forge or reforge an item. |
| **Schematic** | A blueprint defining required materials, skills, forging stages, and quality criteria. |
| **Material / Ingot** | Scarce raw stock (mithril, star-iron, mallorn timber, elven silver) tracked in the Materials service. |
| **Forge Job** | Workshop execution tracking a commission through physical stages (smelting, shaping, tempering, quenching, inscription). |

## Initial RBAC Roles

| Role | Responsibility |
| --- | --- |
| `steward` | Forge administrator — onboards/deactivates identities, manages roles, oversees forge operations. |
| `master_smith` | Senior artisan — enriches smith profiles/ranks/specialties, approves complex commissions, supervises workshop jobs. |
| `smith` | Forge worker — updates own availability/progress and works assigned forge jobs. |
| `patron` | External requester (Elf-lord, Ranger, emissary) — submits and tracks commissions. |

## Bounded Contexts (Incremental Build Order)

1. **Identity (`identity`, Go — Slice 1):** Authentication (Argon2id), short-lived Ed25519 Access JWTs + JWKS, revocable DB-backed Refresh Tokens, RBAC roles, and identity lifecycle events.
2. **Smiths / Workforce (`smiths`, Rust — Slice 2):** Forge worker roster, specialties, ranks, and availability; auto-provisioned and deactivated via Identity NATS events and enriched via REST API.
3. **Materials (`materials`, Swift — Slice 3):** Scarce raw-material ledger and atomic stock reservations (exposing internal gRPC per ADR 0008 + REST).
4. **Commissions *(Planned — Slice 5)*:** Patron order intake, material reservation (gRPC to `materials`), smith coordination, and lifecycle tracking.
5. **Treasury / Billing (`treasury` — *Planned — Slice 6*):** Commercial payment collection for commissions — invoices, deposits, final settlements, refunds, and revenue ledger (we are a for-profit forge!).
6. **Procurement / Suppliers (`procurement` — *Planned — Slice 7*):** Consumes `LowStockDetected` events from `materials` to automatically issue deduplicated purchase orders to external providers, track deliveries, and restock the vault upon receipt.
7. **Traefik Gateway & Microfrontends Refactoring *(Planned — Slice 8)*:** Second architectural refactoring round swapping the edge gateway from Caddy → **Traefik** (YAML file provider, middlewares, dashboard; keeping Caddy inside static SPA containers) and evolving `rivendell-forge-web` into a thin App Shell (Host) + independently deployable domain Remotes via runtime Module Federation (`@module-federation/vite`). Tracked in [dev/slice-8-microfrontends-plan.md](../dev/slice-8-microfrontends-plan.md).
8. **Workshop *(Planned)*:** Furnace/smith scheduling and forging stage state machine.
9. **Lorekeeper *(Planned AI Service — Slice 9)*:** AI-powered schematic search (`pgvector`) and commission/forging advisor.
