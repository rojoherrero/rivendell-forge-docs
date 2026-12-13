# Protobuf Event Contracts (`proto/`)

Authoritative async event schemas for **The Forge of Rivendell**, managed with [Buf](https://buf.build/) (see [ADR 0002](../docs/adr/0002-polyrepo-and-contracts.md)).

## Naming & NATS Subject Conventions

- Protobuf packages follow `forge.<context>.v<major>` (e.g., `forge.identity.v1`).
- NATS JetStream streams are scoped per context: `FORGE_IDENTITY` (`forge.identity.v1.>`).
- Every event message embeds `forge.common.v1.EventMetadata` as field `1`.

## Linting & Breaking Checks

With `buf` installed locally:

```bash
cd proto
buf lint
```

Or via Podman (no local `buf` installation required):

```bash
podman run --rm -v "$(pwd)/proto:/workspace:ro,Z" -w /workspace \
  docker.io/bufbuild/buf:latest lint
```

## Generating Code in Service Repositories

Each microservice keeps its own `buf.gen.yaml` and runs `buf generate` against a local sibling checkout or pinned git tag of `rivendell-forge-docs`:

```bash
# Local sibling repo during development
buf generate ../rivendell-forge-docs/proto

# Or pinned to a git tag
buf generate https://github.com/<you>/rivendell-forge-docs.git#subdir=proto,tag=v0.1.0
```
