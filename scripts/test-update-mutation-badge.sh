#!/usr/bin/env bash
# Self-test for scripts/update-mutation-badge.sh covering cargo-mutants,
# gremlins, StrykerJS JSON schemas, color bands, and --min-score gating.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TARGET="$SCRIPT_DIR/update-mutation-badge.sh"

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

assert_contains() {
  local file="$1"
  local expected="$2"
  local label="$3"
  if ! grep -Fq "$expected" "$file"; then
    echo "FAIL [$label]: expected '$expected' in $file, got:" >&2
    cat "$file" >&2
    exit 1
  fi
}

make_readme() {
  local path="$1"
  cat > "$path" <<'EOF'
# Sample Service

![Coverage](https://img.shields.io/badge/coverage-90.0%25-brightgreen) ![Mutation](https://img.shields.io/badge/mutation-0.0%25-red)
EOF
}

# 1. cargo-mutants >= 85% (brightgreen) + --min-score 85 PASS
cat > "$TMP_DIR/cargo-pass.json" <<'EOF'
{"total_mutants": 22, "caught": 18, "missed": 2, "timeout": 0, "unviable": 2}
EOF
make_readme "$TMP_DIR/readme-cargo.md"
"$TARGET" "$TMP_DIR/readme-cargo.md" --from-cargo-mutants "$TMP_DIR/cargo-pass.json" --min-score 85 >/dev/null
assert_contains "$TMP_DIR/readme-cargo.md" "![Mutation](https://img.shields.io/badge/mutation-90.0%25-brightgreen)" "cargo-pass"

# 2. cargo-mutants below --min-score 85 FAIL (and README unchanged)
cat > "$TMP_DIR/cargo-fail.json" <<'EOF'
{"total_mutants": 20, "caught": 16, "missed": 3, "timeout": 1, "unviable": 0}
EOF
make_readme "$TMP_DIR/readme-cargo-fail.md"
if "$TARGET" "$TMP_DIR/readme-cargo-fail.md" --from-cargo-mutants "$TMP_DIR/cargo-fail.json" --min-score 85 >/dev/null 2>&1; then
  echo "FAIL [cargo-fail]: expected non-zero exit for 80.0% < 85%" >&2
  exit 1
fi
assert_contains "$TMP_DIR/readme-cargo-fail.md" "mutation-0.0%25-red" "cargo-fail-readme-unchanged"

# 3. gremlins yellow band (75.0%) without --min-score
cat > "$TMP_DIR/gremlins-yellow.json" <<'EOF'
{"schema_version": 1, "test_efficacy": 75.0, "mutations_coverage": 100.0, "mutants_killed": 15, "mutants_lived": 5, "mutants_not_covered": 0, "mutants_timed_out": 0, "mutants_not_viable": 1}
EOF
make_readme "$TMP_DIR/readme-gremlins.md"
"$TARGET" "$TMP_DIR/readme-gremlins.md" --from-gremlins "$TMP_DIR/gremlins-yellow.json" >/dev/null
assert_contains "$TMP_DIR/readme-gremlins.md" "![Mutation](https://img.shields.io/badge/mutation-75.0%25-yellow)" "gremlins-yellow"

# 4. gremlins >= 85% with --min-score 85 PASS
cat > "$TMP_DIR/gremlins-pass.json" <<'EOF'
{"schema_version": 1, "test_efficacy": 96.875, "mutations_coverage": 100.0, "mutants_killed": 31, "mutants_lived": 1, "mutants_not_covered": 0, "mutants_timed_out": 0, "mutants_not_viable": 0}
EOF
make_readme "$TMP_DIR/readme-gremlins-pass.md"
"$TARGET" "$TMP_DIR/readme-gremlins-pass.md" --from-gremlins "$TMP_DIR/gremlins-pass.json" --min-score 85 >/dev/null
assert_contains "$TMP_DIR/readme-gremlins-pass.md" "![Mutation](https://img.shields.io/badge/mutation-96.9%25-brightgreen)" "gremlins-pass"

# 5. StrykerJS (Killed + Timeout) / (Killed + Timeout + Survived + NoCoverage) ignoring Ignored/CompileError
cat > "$TMP_DIR/stryker-pass.json" <<'EOF'
{
  "files": {
    "src/api/client.ts": {
      "mutants": [
        {"status": "Killed"},
        {"status": "Killed"},
        {"status": "Killed"},
        {"status": "Killed"},
        {"status": "Killed"},
        {"status": "Timeout"},
        {"status": "Survived"},
        {"status": "Ignored"},
        {"status": "CompileError"}
      ]
    }
  }
}
EOF
make_readme "$TMP_DIR/readme-stryker.md"
"$TARGET" "$TMP_DIR/readme-stryker.md" --from-stryker "$TMP_DIR/stryker-pass.json" --min-score 85 >/dev/null
assert_contains "$TMP_DIR/readme-stryker.md" "![Mutation](https://img.shields.io/badge/mutation-85.7%25-brightgreen)" "stryker-pass"

# 6. Missing report with --min-score MUST fail
if "$TARGET" "$TMP_DIR/readme-stryker.md" --from-stryker "$TMP_DIR/missing.json" --min-score 85 >/dev/null 2>&1; then
  echo "FAIL [missing-report]: expected non-zero exit when report missing with --min-score" >&2
  exit 1
fi

# 7. Zero mutants with --min-score 85 MUST fail
cat > "$TMP_DIR/cargo-empty.json" <<'EOF'
{"total_mutants": 0, "caught": 0, "missed": 0, "timeout": 0, "unviable": 0}
EOF
if "$TARGET" "$TMP_DIR/readme-cargo.md" --from-cargo-mutants "$TMP_DIR/cargo-empty.json" --min-score 85 >/dev/null 2>&1; then
  echo "FAIL [zero-mutants]: expected non-zero exit for 0 mutants with --min-score 85" >&2
  exit 1
fi

echo "PASS: all 7 update-mutation-badge.sh test cases passed"
