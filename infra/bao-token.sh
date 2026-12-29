#!/usr/bin/env bash
set -euo pipefail

# Prints the local development OpenBao root token from the rivendell-forge_openbao_data
# volume on demand (e.g. for logging into the OpenBao Web UI at http://localhost:8200
# or running `BAO_TOKEN=$(./bao-token.sh) bao ...`).
#
# The token is intentionally never printed during `./up.sh` startup.

VOLUME_NAME="rivendell-forge_openbao_data"

if ! podman volume exists "${VOLUME_NAME}" 2>/dev/null; then
  echo "[forge] OpenBao volume '${VOLUME_NAME}' does not exist yet. Start the stack with ./up.sh --prod first." >&2
  exit 1
fi

token="$(
  podman run --rm \
    --user 0:0 \
    --entrypoint /bin/sh \
    -v "${VOLUME_NAME}:/openbao/file:ro" \
    quay.io/openbao/openbao:2 \
    -c 'if [ ! -f /openbao/file/.bootstrap ]; then exit 2; fi; awk -F= "/^ROOT_TOKEN=/ {print substr(\$0, index(\$0, \"=\") + 1)}" /openbao/file/.bootstrap'
)" || {
  echo "[forge] OpenBao has not been initialized yet (.bootstrap missing in ${VOLUME_NAME})." >&2
  exit 1
}

if [[ -z "${token}" ]]; then
  echo "[forge] Could not extract ROOT_TOKEN from ${VOLUME_NAME}." >&2
  exit 1
fi

printf '%s\n' "${token}"
