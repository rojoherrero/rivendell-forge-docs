#!/usr/bin/env bash
# Updates the shields.io mutation badge in a module's README.md from
# cargo-mutants (outcomes.json), gremlins (report.json), or StrykerJS (mutation.json),
# and optionally enforces a minimum mutation score gate (--min-score <pct>).
#
# Usage:
#   update-mutation-badge.sh <readme-path> --from-cargo-mutants <outcomes.json> [--min-score <pct>]
#   update-mutation-badge.sh <readme-path> --from-gremlins <report.json> [--min-score <pct>]
#   update-mutation-badge.sh <readme-path> --from-stryker <mutation.json> [--min-score <pct>]
set -euo pipefail

usage() {
  cat >&2 <<'EOF'
Usage: update-mutation-badge.sh <readme-path> (--from-cargo-mutants <outcomes.json> | --from-gremlins <report.json> | --from-stryker <mutation.json>) [--min-score <pct>]
EOF
  exit 1
}

if [ "$#" -ne 3 ] && [ "$#" -ne 5 ]; then
  usage
fi

README_PATH="$1"
MODE="$2"
DATA_FILE="$3"
MIN_SCORE=""

if [ "$#" -eq 5 ]; then
  if [ "$4" != "--min-score" ]; then
    usage
  fi
  MIN_SCORE="$5"
fi

case "$MODE" in
  --from-cargo-mutants|--from-gremlins|--from-stryker)
    ;;
  *)
    echo "Unknown mode: $MODE" >&2
    usage
    ;;
esac

if [ ! -f "$DATA_FILE" ]; then
  if [ -n "$MIN_SCORE" ]; then
    echo "ERROR: mutation report not found: $DATA_FILE" >&2
    exit 1
  fi
  exit 0
fi

PARSED="$(python3 - "$MODE" "$DATA_FILE" "$MIN_SCORE" <<'PY'
import json
import sys

mode, data_file, min_score_raw = sys.argv[1], sys.argv[2], sys.argv[3]

with open(data_file, "r", encoding="utf-8") as fh:
    data = json.load(fh)

if mode == "--from-cargo-mutants":
    caught = int(data.get("caught", 0))
    missed = int(data.get("missed", 0))
    timeout = int(data.get("timeout", 0))
    unviable = int(data.get("unviable", 0))
    denom = caught + missed + timeout
    score = (caught / denom * 100.0) if denom > 0 else 0.0
    detail = f"caught={caught} missed={missed} timeout={timeout} unviable={unviable}"
elif mode == "--from-gremlins":
    killed = int(data.get("mutants_killed", 0))
    lived = int(data.get("mutants_lived", 0))
    not_covered = int(data.get("mutants_not_covered", 0))
    timed_out = int(data.get("mutants_timed_out", 0))
    not_viable = int(data.get("mutants_not_viable", 0))
    denom = killed + lived
    if denom > 0 and "test_efficacy" in data and data["test_efficacy"] is not None:
        score = float(data["test_efficacy"])
    else:
        score = (killed / denom * 100.0) if denom > 0 else 0.0
    cov = float(data.get("mutations_coverage", 0.0))
    detail = (
        f"killed={killed} lived={lived} not_covered={not_covered} "
        f"timed_out={timed_out} not_viable={not_viable} mutant_cov={cov:.1f}%"
    )
elif mode == "--from-stryker":
    files = data.get("files", {})
    counts = {
        "Killed": 0,
        "Timeout": 0,
        "Survived": 0,
        "NoCoverage": 0,
        "Ignored": 0,
        "CompileError": 0,
        "RuntimeError": 0,
    }
    for file_info in files.values():
        for mutant in file_info.get("mutants", []):
            status = mutant.get("status", "")
            if status in counts:
                counts[status] += 1
    detected = counts["Killed"] + counts["Timeout"]
    undetected = counts["Survived"] + counts["NoCoverage"]
    denom = detected + undetected
    score = (detected / denom * 100.0) if denom > 0 else 0.0
    detail = (
        f"killed={counts['Killed']} timeout={counts['Timeout']} "
        f"survived={counts['Survived']} no_cov={counts['NoCoverage']} "
        f"ignored={counts['Ignored']}"
    )
else:
    sys.stderr.write(f"Unsupported mode: {mode}\n")
    sys.exit(1)

pct_str = f"{score:.1f}"
if score >= 85.0:
    color = "brightgreen"
elif score >= 70.0:
    color = "yellow"
else:
    color = "red"

failed = False
if min_score_raw:
    try:
        min_score = float(min_score_raw)
    except ValueError:
        sys.stderr.write(f"ERROR: invalid --min-score value: {min_score_raw}\n")
        sys.exit(1)
    if denom == 0 and min_score > 0.0:
        failed = True
    elif score + 1e-9 < min_score:
        failed = True

print(f"{pct_str}|{color}|{detail}|{'FAIL' if failed else 'PASS'}")
PY
)"

IFS='|' read -r PCT COLOR DETAIL STATUS <<< "$PARSED"
echo "Mutation score: ${PCT}% (${DETAIL})"

if [ "$STATUS" = "FAIL" ]; then
  echo "ERROR: mutation score ${PCT}% is below required minimum ${MIN_SCORE}%" >&2
  exit 1
fi

if [ ! -f "$README_PATH" ]; then
  exit 0
fi

BADGE="![Mutation](https://img.shields.io/badge/mutation-${PCT}%25-${COLOR})"

if ! grep -qE '!\[Mutation\]\(https://img\.shields\.io/badge/mutation-[^)]*\)' "$README_PATH"; then
  exit 0
fi

TMP_FILE="$(mktemp)"
awk -v badge="$BADGE" '
  {
    gsub(/!\[Mutation\]\(https:\/\/img\.shields\.io\/badge\/mutation-[^)]*\)/, badge)
    print
  }
' "$README_PATH" > "$TMP_FILE"
mv "$TMP_FILE" "$README_PATH"
echo "Updated mutation badge in $README_PATH -> ${PCT}% (${COLOR})"
