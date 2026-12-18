#!/usr/bin/env bash
set -euo pipefail

# Stops and removes The Forge of Rivendell local Compose stack (infra/compose.yml).
#
# Usage:
#   ./down.sh            Stop and remove containers & network (preserves DB/NATS volumes)
#   ./down.sh --reset    Stop, remove containers & network, AND wipe dev Postgres/NATS volumes
#   ./down.sh -h|--help  Show this help message

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
COMPOSE_FILE="${SCRIPT_DIR}/compose.yml"

RESET=0
EXTRA_ARGS=()

while [[ $# -gt 0 ]]; do
  case "$1" in
    --reset)
      RESET=1
      shift
      ;;
    -h|--help)
      sed -n '3,9p' "$0" | sed 's/^# \{0,1\}//'
      exit 0
      ;;
    *)
      EXTRA_ARGS+=("$1")
      shift
      ;;
  esac
done

echo "[forge] Stopping stack..."
podman-compose -f "${COMPOSE_FILE}" down "${EXTRA_ARGS[@]}"

if [[ "${RESET}" == "1" ]]; then
  echo "[forge] Removing dev Postgres & NATS volumes..."
  podman volume rm -f rivendell-forge_postgres_data rivendell-forge_nats_data >/dev/null 2>&1 || true
fi

echo "[forge] Stack stopped."
