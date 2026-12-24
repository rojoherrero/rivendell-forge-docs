#!/usr/bin/env bash
# Updates the shields.io coverage badge in a module's README.md from a Go coverprofile or LCOV file.
# Usage:
#   update-coverage-badge.sh <readme-path> --from-go <coverage.out>
#   update-coverage-badge.sh <readme-path> --from-lcov <lcov.info>
set -euo pipefail

if [ "$#" -ne 3 ]; then
  echo "Usage: $0 <readme-path> (--from-go <coverage.out> | --from-lcov <lcov.info>)" >&2
  exit 1
fi

README_PATH="$1"
MODE="$2"
DATA_FILE="$3"

if [ ! -f "$README_PATH" ] || [ ! -f "$DATA_FILE" ]; then
  exit 0
fi

case "$MODE" in
  --from-go)
    PCT="$(go tool cover -func="$DATA_FILE" | awk '/^total:/ { gsub(/%/, "", $NF); printf "%.1f", $NF }')"
    ;;
  --from-lcov)
    PCT="$(awk -F: '/^LH:/ { lh += $2 } /^LF:/ { lf += $2 } END { if (lf > 0) printf "%.1f", (lh / lf) * 100; else printf "0.0" }' "$DATA_FILE")"
    ;;
  *)
    echo "Unknown mode: $MODE" >&2
    exit 1
    ;;
esac

if [ -z "$PCT" ]; then
  exit 0
fi

COLOR="$(awk -v p="$PCT" 'BEGIN { if (p >= 80.0) print "brightgreen"; else if (p >= 60.0) print "yellow"; else print "red" }')"
BADGE="![Coverage](https://img.shields.io/badge/coverage-${PCT}%25-${COLOR})"

TMP_FILE="$(mktemp)"
awk -v badge="$BADGE" '
  {
    gsub(/!\[Coverage\]\(https:\/\/img\.shields\.io\/badge\/coverage-[^)]*\)/, badge)
    print
  }
' "$README_PATH" > "$TMP_FILE"
mv "$TMP_FILE" "$README_PATH"
echo "Updated coverage badge in $README_PATH -> ${PCT}% (${COLOR})"
