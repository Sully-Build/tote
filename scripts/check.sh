#!/usr/bin/env bash
# The one gate (BUILD_PLAN.md, S0). Every slice must pass it before it lands,
# (there is no CI; this local run is the only gate).
#
# Usage:  scripts/check.sh            (from any folder or worktree; it checks
#                                      the checkout it lives in)
# Env:    TOTE_CHECK_STEP_TIMEOUT     seconds per step before it is killed
#                                      (default 900)
#
# Exits 0 only when every step passes. It stops at the first failure, so the
# last "FAIL" line names the step to fix. A step that a later slice adds
# (protocol:check from S1) prints SKIP only while the thing it checks does not
# exist. Once protocol/tote.schema.json exists, a missing protocol:check
# script fails the gate, so no slice can turn the check off by deleting it.
#
# scripts/check-selftest.sh proves this script fails when it should.

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

STEP_TIMEOUT="${TOTE_CHECK_STEP_TIMEOUT:-900}"
START_TIME=$SECONDS

say() { printf '%s\n' "$*"; }

fail() {
  say "FAIL: $*"
  say "check.sh: FAILED after $((SECONDS - START_TIME))s"
  exit 1
}

# alarm 0 in perl turns the limit off, so a typo here would let a hung step
# block the queue forever. Refuse anything but a positive whole number.
[[ $STEP_TIMEOUT =~ ^[1-9][0-9]*$ ]] ||
  fail "TOTE_CHECK_STEP_TIMEOUT must be a positive whole number of seconds (got '$STEP_TIMEOUT')"

# Runs a command in its own process group under a time limit. A hung test or
# build (for example one waiting on a pasteboard or a permission prompt) is
# killed with its children instead of blocking the overnight queue forever.
# Uses perl because macOS has no `timeout` on every runner; perl ships with
# macOS. Exit status 124 means the limit was hit.
with_limit() {
  local limit=$1
  shift
  perl -e '
    my $limit = shift @ARGV;
    my $pid = fork();
    die "fork: $!\n" unless defined $pid;
    if ($pid == 0) { setpgrp(0, 0); exec { $ARGV[0] } @ARGV or die "exec $ARGV[0]: $!\n"; }
    my $stop = sub { kill "TERM", -$pid; sleep 3; kill "KILL", -$pid; };
    $SIG{INT} = $SIG{TERM} = sub { $stop->(); exit 130; };
    $SIG{ALRM} = sub { print STDERR "timed out after ${limit}s\n"; $stop->(); exit 124; };
    alarm $limit;
    waitpid($pid, 0);
    my $status = $?;
    kill "KILL", -$pid;  # sweep children the step left behind (a stray fake helper)
    exit($status & 127 ? 128 + ($status & 127) : $status >> 8);
  ' "$limit" "$@" </dev/null
}

# step <name> <command...>: run one gate step and stop the gate if it fails.
step() {
  local name=$1
  shift
  local began=$SECONDS
  say ""
  say "==> $name"
  if with_limit "$STEP_TIMEOUT" "$@"; then
    say "PASS: $name ($((SECONDS - began))s)"
  else
    fail "$name (exit $?)"
  fi
}

skip() { say ""; say "SKIP: $*"; }

require_tool() {
  command -v "$1" >/dev/null 2>&1 || fail "'$1' is not on PATH ($2)"
}

# True when package.json in folder $1 defines npm script $2.
has_npm_script() {
  [[ -f "$1/package.json" ]] || return 1
  node -e 'const p = require(process.argv[1]); process.exit(p.scripts && p.scripts[process.argv[2]] ? 0 : 1)' \
    "$ROOT/$1/package.json" "$2"
}

# Installs the npm dependencies of folder $1 from its lockfile when they are
# missing or older than the lockfile. `npm ci` fails when package.json and
# package-lock.json disagree, which is the strict behaviour we want.
npm_deps() {
  local dir=$1
  [[ -f "$dir/package-lock.json" ]] || fail "$dir/package-lock.json is missing; commit the lockfile"
  if [[ ! -f "$dir/node_modules/.package-lock.json" || "$dir/package-lock.json" -nt "$dir/node_modules/.package-lock.json" ]]; then
    step "npm ci ($dir)" npm --prefix "$dir" ci --no-audit --no-fund
  fi
}

say "check.sh: $ROOT (step limit ${STEP_TIMEOUT}s)"
require_tool swift "install Xcode 26 or a Swift 6.2 toolchain"
require_tool node "install Node 22.18 or newer"
require_tool npm "install Node 22.18 or newer"
require_tool perl "ships with macOS"

# --- Swift ------------------------------------------------------------------
step "swift format lint" swift format lint --strict --recursive Package.swift Sources Tests
step "swift build" swift build
step "swift test" swift test
# The real helper binary, bundled and spoken to over stdio in --headless mode
# (no windows, pasteboard or permission reads). Added by S7.
step "helper smoke" node scripts/helper-smoke.mts

# --- npm client ---------------------------------------------------------------
if [[ -f npm/package.json ]]; then
  npm_deps npm
  step "npm typecheck" npm --prefix npm run typecheck
  step "npm test" npm --prefix npm test
  # Builds the package (prepack) and checks the files a publish would
  # upload: no source maps or tests, LICENSE, README and dist/ present.
  step "npm pack files" node scripts/npm-pack-check.mts
else
  fail "npm/package.json is missing"
fi

# --- protocol (added by S1) ---------------------------------------------------
# protocol:test runs the generator's own tests, including the proof that
# protocol:check fails on stale files; protocol:check then compares the
# committed Swift and TypeScript with what the schema generates.
if has_npm_script . "protocol:check"; then
  if [[ -f package-lock.json ]]; then npm_deps .; fi
  has_npm_script . "protocol:test" || fail "./package.json has 'protocol:check' but no 'protocol:test' script"
  step "protocol tests" npm run protocol:test
  step "protocol:check" npm run protocol:check
elif [[ -f protocol/tote.schema.json ]]; then
  fail "protocol/tote.schema.json exists but ./package.json has no 'protocol:check' script"
else
  skip "protocol:check (no protocol/tote.schema.json yet; S1 adds it)"
fi

say ""
say "check.sh: PASSED in $((SECONDS - START_TIME))s"
