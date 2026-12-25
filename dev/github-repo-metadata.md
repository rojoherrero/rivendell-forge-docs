# GitHub Repository Descriptions & Topics (Pending)

> Tracking GitHub **About** metadata (Description + Topics) for **The Forge of Rivendell** repositories.
>
> **Already updated:** `rivendell-forge-docs`, `rivendell-forge-web`, `rivendell-forge-gateway`, `rivendell-forge-identity`, `rivendell-forge-smiths`.

---

## Remaining Repositories

### - [ ] `rivendell-forge-commissions`

**Description:**
```text
Commission intake, quoting, atomic gRPC material reservation orchestration, local smith projections, and order lifecycle microservice in Go (PostgreSQL/sqlc, gRPC, NATS JetStream, OpenTelemetry).
```

**Topics:**
```text
go microservices grpc protobuf nats-jetstream postgresql sqlc transactional-outbox event-driven hexagonal-architecture jwt jwks openbao opentelemetry distroless
```

---

### - [ ] `rivendell-forge-materials`

**Description:**
```text
Scarce raw-material inventory ledger and atomic stock reservation microservice (REST + internal gRPC, PostgreSQL, NATS JetStream Outbox, Reservation TTL Sweeper, OpenTelemetry) — currently Swift 6 (frozen, rewrite in Rust/Go scheduled).
```

**Topics:**
```text
swift hummingbird grpc protobuf microservices postgresql nats-jetstream transactional-outbox hexagonal-architecture jwt jwks openbao opentelemetry
```

---

### - [ ] `rivendell-forge-mf-inventory`

**Description:**
```text
Inventory microfrontend remote (mf_inventory) for The Forge of Rivendell — React 19, TypeScript, and Vite Module Federation serving the Materials Vault on rootless Rust static-web-server.
```

**Topics:**
```text
microfrontends module-federation react typescript vite tailwindcss tanstack-query openapi static-web-server
```

---

### - [ ] `rivendell-forge-mf-workforce`

**Description:**
```text
Workforce microfrontend remote (mf_workforce) for The Forge of Rivendell — React 19, TypeScript, and Vite Module Federation serving the Forge Roster, Workbench, and Identity Directory.
```

**Topics:**
```text
microfrontends module-federation react typescript vite tailwindcss tanstack-query openapi static-web-server
```

---

### - [ ] `rivendell-forge-mf-commerce`

**Description:**
```text
Zero-React Commerce microfrontend remote (mf_commerce) built in pure Go + WebAssembly (GOOS=js GOARCH=wasm) serving the Staff Commissions workflow on rootless Rust static-web-server.
```

**Topics:**
```text
go webassembly wasm microfrontends hexagonal-architecture openapi static-web-server frontend zero-dependencies
```
