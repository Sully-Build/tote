#!/usr/bin/env bash
# Self-test for scripts/check.sh. The gate decides whether every slice lands,
# so a gate that passes a broken slice (for example a `step` that stops
# calling `fail`) would let every later slice land red without anyone seeing.
# This runs the gate against a temporary copy of the checkout (with any
# uncommitted changes) and asserts its verdict for each case below.
#
# Usage:  scripts/check-selftest.sh   (from any folder; about 30-60 s)
# CI runs it after the gate. check.sh does not call it, to stay fast.

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
WORK="$(mktemp -d "${TMPDIR:-/tmp}/tote-check-selftest.XXXXXX")"
COPY="$WORK/tote"
trap 'rm -rf "$WORK"' EXIT

FAILURES=0

# Copy tracked and untracked (not ignored) files that exist on disk. No
# .build or node_modules, so the first run is cold, as in CI.
mkdir -p "$COPY"
(cd "$ROOT" && git ls-files -z --cached --others --exclude-standard) |
  while IFS= read -r -d '' file; do
    if [[ -f "$ROOT/$file" ]]; then
      mkdir -p "$COPY/$(dirname "$file")"
      cp -p "$ROOT/$file" "$COPY/$file"
    fi
  done

# expect <name> <exit code> <line the output must contain> [env...]
# Runs the gate in the copy with the given environment and checks the result.
expect() {
  local name=$1 want_code=$2 want_line=$3
  shift 3
  local log="$WORK/last.log" code=0
  env TOTE_CHECK_STEP_TIMEOUT=300 "$@" "$COPY/scripts/check.sh" >"$log" 2>&1 || code=$?
  if [[ $code -eq $want_code ]] && grep -qF -- "$want_line" "$log"; then
    printf 'ok    %s\n' "$name"
  else
    printf 'FAIL  %s: want exit %s and "%s", got exit %s. Last lines:\n' \
      "$name" "$want_code" "$want_line" "$code"
    tail -n 15 "$log" | sed 's/^/      /'
    FAILURES=$((FAILURES + 1))
  fi
}

# Puts one file of the copy back as it is in the source checkout.
restore() { cp -p "$ROOT/$1" "$COPY/$1"; }

expect "bad step limit is refused" 1 "TOTE_CHECK_STEP_TIMEOUT must be" \
  TOTE_CHECK_STEP_TIMEOUT=abc

expect "clean copy passes" 0 "check.sh: PASSED"

swift_test="Tests/ToteCoreTests/ToteCoreTests.swift"
cat >>"$COPY/$swift_test" <<'EOF'

@Test func selfTestBrokenOnPurpose() {
  #expect(Bool(false))
}
EOF
expect "failing Swift test fails the gate" 1 "FAIL: swift test"
restore "$swift_test"

# Uses the real schema once there is one, so the earlier steps (the protocol
# round-trip tests read it) still pass and only the missing script fails.
mkdir -p "$COPY/protocol"
[[ -f "$COPY/protocol/tote.schema.json" ]] || printf '{}\n' >"$COPY/protocol/tote.schema.json"
had_root_package=0
if [[ -f "$COPY/package.json" ]]; then
  had_root_package=1
  mv "$COPY/package.json" "$WORK/package.json.saved"
fi
expect "schema without protocol:check fails the gate" 1 \
  "has no 'protocol:check' script"
if [[ $had_root_package -eq 1 ]]; then mv "$WORK/package.json.saved" "$COPY/package.json"; fi
if [[ -f "$ROOT/protocol/tote.schema.json" ]]; then
  restore protocol/tote.schema.json
else
  rm "$COPY/protocol/tote.schema.json"
fi

if [[ -f "$COPY/protocol/tote.schema.json" ]]; then
  generated="npm/src/protocol.generated.ts"
  printf '// hand edit\n' >>"$COPY/$generated"
  expect "stale generated protocol file fails the gate" 1 "FAIL: protocol:check"
  restore "$generated"
fi

hang_test="npm/test/selftest-hang.test.ts"
cat >"$COPY/$hang_test" <<'EOF'
import { test } from 'node:test';

test('hangs on purpose', () => new Promise<void>(() => setInterval(() => {}, 1000)));
EOF
expect "hung step is killed at the limit" 1 "timed out after 20s" \
  TOTE_CHECK_STEP_TIMEOUT=20
rm "$COPY/$hang_test"

if [[ $FAILURES -gt 0 ]]; then
  printf 'check-selftest.sh: %s case(s) FAILED\n' "$FAILURES"
  exit 1
fi
printf 'check-selftest.sh: all cases passed\n'
