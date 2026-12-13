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
3. **Commissions *(Planned — Slice 3+)*:** Patron order intake, skill/material coordination, and lifecycle tracking.
4. **Materials (`materials`, Swift — *Planned*):** Scarce raw-material ledger and atomic stock reservations (exposing internal gRPC per ADR 0008 + lightweight REST).
5. **Workshop *(Planned)*:** Furnace/smith scheduling and forging stage state machine.
6. **Lorekeeper *(Planned AI Service)*:** AI-powered schematic search (`pgvector`) and commission/forging advisor.
