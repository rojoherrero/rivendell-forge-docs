#!/usr/bin/env bash
set -euo pipefail

# Rebuilds all service images and starts The Forge of Rivendell stack (infra/compose.yml).
#
# Usage:
#   ./up.sh                  Rebuild images (--network=host) and start stack in background
#   ./up.sh --observability  Also start Grafana LGTM (--profile observability) and enable OTLP traces & logs
#   ./up.sh --no-cache       Force a clean cold rebuild (no layer cache) and start stack
#   ./up.sh --no-build       Skip image rebuild and start existing images
#   ./up.sh --reset          Wipe dev OpenBao, Postgres, NATS & LGTM volumes before starting fresh
#   ./up.sh --logs           Tail Compose logs after starting
#   ./up.sh -h|--help        Show this help message

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
COMPOSE_FILE="${SCRIPT_DIR}/compose.yml"

BUILD=1
NO_CACHE=0
RESET=0
LOGS=0
OBSERVABILITY=0
EXTRA_ARGS=()

while [[ $# -gt 0 ]]; do
  case "$1" in
    -b|--build)
      BUILD=1
      shift
      ;;
    --no-build)
      BUILD=0
      shift
      ;;
    --no-cache)
      BUILD=1
      NO_CACHE=1
      shift
      ;;
    --observability)
      OBSERVABILITY=1
      shift
      ;;
    --reset)
      RESET=1
      shift
      ;;
    -f|--logs)
      LOGS=1
      shift
      ;;
    -h|--help)
      sed -n '3,13p' "$0" | sed 's/^# \{0,1\}//'
      exit 0
      ;;
    *)
      EXTRA_ARGS+=("$1")
      shift
      ;;
  esac
done

# Tear down any already-running stack containers (including observability profile) first
# to avoid rootless Podman/crun `exec.fifo: No such file or directory` errors on re-run.
# Named data volumes are preserved unless --reset is passed.
podman-compose --profile observability -f "${COMPOSE_FILE}" down >/dev/null 2>&1 || true

if [[ "${RESET}" == "1" ]]; then
  echo "[forge] Removing dev OpenBao, Postgres, NATS, LGTM & tmpfs secret volumes..."
  podman volume rm -f \
    rivendell-forge_openbao_data \
    rivendell-forge_postgres_data \
    rivendell-forge_nats_data \
    rivendell-forge_lgtm_data \
    rivendell-forge_secrets_postgres \
    rivendell-forge_secrets_identity \
    rivendell-forge_secrets_smiths \
    rivendell-forge_secrets_materials \
    rivendell-forge_secrets_commissions >/dev/null 2>&1 || true
fi

PROFILE_ARGS=()
if [[ "${OBSERVABILITY}" == "1" ]]; then
  PROFILE_ARGS=(--profile observability)
  export OTEL_EXPORTER_OTLP_ENDPOINT="${OTEL_EXPORTER_OTLP_ENDPOINT:-http://otel-lgtm:4318}"
  export GATEWAY_OTEL_ENDPOINT="${GATEWAY_OTEL_ENDPOINT:-http://otel-lgtm:4318}"
  export CADDY_TRACING_SNIPPET="tracing.enabled.caddy"
else
  export OTEL_EXPORTER_OTLP_ENDPOINT=""
  export GATEWAY_OTEL_ENDPOINT=""
  export CADDY_TRACING_SNIPPET="tracing.disabled.caddy"
fi

if [[ "${BUILD}" == "1" ]]; then
  BUILD_ARGS="--network=host"
  if [[ "${NO_CACHE}" == "1" ]]; then
    BUILD_ARGS="--network=host --no-cache"
    echo "[forge] Clean-rebuilding images (--network=host --no-cache) and starting stack..."
  else
    echo "[forge] Building images (--network=host) and starting stack..."
  fi
  podman-compose --podman-build-args="${BUILD_ARGS}" "${PROFILE_ARGS[@]}" -f "${COMPOSE_FILE}" up -d --build "${EXTRA_ARGS[@]}"
else
  echo "[forge] Starting stack (skipping build)..."
  podman-compose "${PROFILE_ARGS[@]}" -f "${COMPOSE_FILE}" up -d "${EXTRA_ARGS[@]}"
fi

if [[ "${OBSERVABILITY}" == "1" ]]; then
  echo "[forge] Stack is up at http://localhost:8080 (OpenBao UI: http://localhost:8200 via ./bao-token.sh; Grafana LGTM UI: http://localhost:3000)"
else
  echo "[forge] Stack is up at http://localhost:8080 (OpenBao UI: http://localhost:8200; token via ./bao-token.sh)"
fi

if [[ "${LOGS}" == "1" ]]; then
  exec podman-compose "${PROFILE_ARGS[@]}" -f "${COMPOSE_FILE}" logs -f
fi
