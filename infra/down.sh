#!/usr/bin/env bash
set -euo pipefail

# Stops and removes The Forge of Rivendell Compose stack across local/prod modes (ADR 0017).
#
# Usage:
#   ./down.sh                   Stop and remove containers & network (preserves all volumes)
#   ./down.sh --reset           Stop, remove containers & network, AND wipe all dev/prod/LGTM volumes + .local-secrets/
#   ./down.sh --reset --local   Stop stack and wipe only local volumes + infra/.local-secrets/ (alias: --env local)
#   ./down.sh --reset --prod    Stop stack and wipe only prod OpenBao/Postgres/NATS/tmpfs volumes (alias: --env prod)
#   ./down.sh --reset --all     Stop stack and wipe all volumes (default for --reset; alias: --env all)
#   ./down.sh -h|--help         Show this help message

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
COMPOSE_BASE="${SCRIPT_DIR}/compose.yml"
COMPOSE_PROD="${SCRIPT_DIR}/compose.prod.yml"
LOCAL_SECRETS_DIR="${SCRIPT_DIR}/.local-secrets"

RESET=0
RESET_ENV="all"
EXTRA_ARGS=()

usage() {
  sed -n '4,12p' "$0" | sed 's/^# \{0,1\}//'
}

validate_reset_env() {
  case "$1" in
    local|prod|all) ;;
    *)
      echo "[forge] Invalid --env value '$1'. Expected 'local', 'prod', or 'all'." >&2
      usage >&2
      exit 1
      ;;
  esac
}

while [[ $# -gt 0 ]]; do
  case "$1" in
    --reset)
      RESET=1
      shift
      ;;
    --local)
      RESET_ENV="local"
      shift
      ;;
    --prod)
      RESET_ENV="prod"
      shift
      ;;
    --all)
      RESET_ENV="all"
      shift
      ;;
    --env)
      if [[ $# -lt 2 ]]; then
        echo "[forge] Missing value for --env (expected 'local', 'prod', or 'all')." >&2
        exit 1
      fi
      RESET_ENV="$2"
      shift 2
      ;;
    --env=*)
      RESET_ENV="${1#--env=}"
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      EXTRA_ARGS+=("$1")
      shift
      ;;
  esac
done

validate_reset_env "${RESET_ENV}"

echo "[forge] Shutting down Compose stack..."
COMPOSE_ARGS=(-f "${COMPOSE_BASE}")
if podman container exists rivendell-forge_openbao_1 2>/dev/null || podman container exists rivendell-forge_openbao-init_1 2>/dev/null; then
  COMPOSE_ARGS+=(-f "${COMPOSE_PROD}")
fi
if podman container exists rivendell-forge_otel-lgtm_1 2>/dev/null; then
  COMPOSE_ARGS=(--profile observability "${COMPOSE_ARGS[@]}")
fi

podman-compose "${COMPOSE_ARGS[@]}" down "${EXTRA_ARGS[@]}" 2>&1 | awk '
  /^Error: no container with (name or ID|ID or name) "rivendell-forge_[^"]*" found: no such container$/ {
    next
  }
  /^rivendell-forge_rivendell_forge$/ {
    print "[forge] Removed network: " $0
    next
  }
  /^[0-9a-f]{64}$/ {
    print "[forge] Removed pod: " substr($0, 1, 12)
    next
  }
  /^rivendell-forge_/ {
    count[$0]++
    if (count[$0] == 1) {
      if (!seen_stop) { print "[forge] Stopped containers:"; seen_stop = 1 }
      print "  - " $0
    } else {
      if (!seen_rm) { print "[forge] Removed containers:"; seen_rm = 1 }
      print "  - " $0
    }
    next
  }
  { print }
'

if [[ "${RESET}" == "1" ]]; then
  if [[ "${RESET_ENV}" == "local" || "${RESET_ENV}" == "all" ]]; then
    echo "[forge] Removing local Postgres, NATS volumes & infra/.local-secrets/..."
    podman volume rm -f \
      rivendell-forge_postgres_data_local \
      rivendell-forge_nats_data_local >/dev/null 2>&1 || true
    rm -rf "${LOCAL_SECRETS_DIR}"
  fi

  if [[ "${RESET_ENV}" == "prod" || "${RESET_ENV}" == "all" ]]; then
    echo "[forge] Removing prod OpenBao, Postgres, NATS & tmpfs secret volumes..."
    podman volume rm -f \
      rivendell-forge_openbao_data \
      rivendell-forge_postgres_data_prod \
      rivendell-forge_nats_data_prod \
      rivendell-forge_secrets_postgres \
      rivendell-forge_secrets_identity \
      rivendell-forge_secrets_smiths \
      rivendell-forge_secrets_materials \
      rivendell-forge_secrets_commissions \
      rivendell-forge_secrets_gateway >/dev/null 2>&1 || true
  fi

  if [[ "${RESET_ENV}" == "all" ]]; then
    echo "[forge] Removing Grafana LGTM & legacy pre-Slice-21 volumes (if any)..."
    podman volume rm -f \
      rivendell-forge_lgtm_data \
      rivendell-forge_postgres_data \
      rivendell-forge_nats_data >/dev/null 2>&1 || true
  fi
fi

echo "[forge] Stack stopped."
