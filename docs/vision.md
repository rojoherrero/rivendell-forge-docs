# Domain Vision: The Forge of Rivendell

> **Status:** Active — evolves incrementally slice by slice.

## Premise

The Forge of Rivendell crafts and reforges legendary arms, armor, and artifacts for allies across Middle-earth. Managing the forge requires coordinating skilled artisans, controlling who has authority to approve work or access rare stores, tracking scarce materials, and guiding commissions through multi-stage crafting.

## Ubiquitous Language

| Term | Meaning |
| --- | --- |
| **Identity** | An authenticated account with credentials and RBAC role(s), uniquely identified by `identity_id`. |
| **Smith** | A forge worker whose profile (specialties, forge rank, availability, active assignments) is linked to an `identity_id`. |
| **Commission** | A patron's request to forge a new item (tailored for **Elves, Dwarves, Men, or Hobbits** — e.g., sizing, balance, and ergonomics), **restore / reforge** battle-worn weapons, armor, or heirlooms (damaged fighting goblins, orcs, or trolls), or place a **bulk realm order** (multi-unit / batch outfitting for allied realms such as Lothlórien, Mirkwood, Lindon, Mithlond, Gondor, Rohan, or Erebor). |
| **Schematic** | A blueprint defining required materials, skills, forging stages, and quality criteria. |
| **Material / Ingot** | Scarce raw stock (mithril, star-iron, mallorn timber, elven silver) tracked in the Materials service. |
| **Forge Job** | Workshop execution tracking a commission through physical stages (smelting, shaping, tempering, quenching, inscription). |

## Initial RBAC Roles

| Role | Responsibility |
| --- | --- |
| `steward` | Forge administrator — onboards/deactivates identities, manages roles, oversees forge operations. |
| `master_smith` | Senior artisan — enriches smith profiles/ranks/specialties, approves complex commissions, supervises workshop jobs. |
| `smith` | Forge worker — updates own availability/progress and works assigned forge jobs. |
| `patron` | External requester — **Elves, Dwarves, Men (Humans), and Hobbits** (individual heroes, Rangers, merchants, or allied realm emissaries for **Lothlórien, Mirkwood, Lindon, Mithlond**, and allied kingdoms) — submits and tracks individual, restoration, and bulk realm commissions. |

## Bounded Contexts

*(See [dev/roadmap.md](../dev/roadmap.md) for the incremental slice schedule, tech stack summary, and platform milestones.)*

- **Identity (`identity`):** Authentication (Argon2id), short-lived Ed25519 Access JWTs + JWKS, revocable DB-backed Refresh Tokens, RBAC roles, and identity lifecycle events.
- **Smiths / Workforce (`smiths`):** Forge worker roster, specialties, ranks, and availability; auto-provisioned and deactivated via Identity events and enriched via REST API.
- **Materials (`materials`):** Scarce raw-material ledger and atomic stock reservations (internal gRPC + REST).
- **Commissions (`commissions`):** Patron order intake, material reservation, smith coordination, and lifecycle tracking.
- **Treasury / Billing (`treasury`):** Commercial payment collection for commissions — invoices, deposits, final settlements, refunds, and revenue ledger (we are a for-profit forge!).
- **Procurement / Suppliers (`procurement`):** Consumes low-stock events from `materials` to issue deduplicated purchase orders to external providers, track deliveries, and restock the vault upon receipt.
- **Workshop (`workshop`):** Furnace/smith scheduling and forging stage state machine.
- **Lorekeeper (`lorekeeper`, AI):** AI-powered schematic search (`pgvector`) and commission/forging advisor.
