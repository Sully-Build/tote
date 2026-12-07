#!/usr/bin/env bash
# R14 memory benchmark. NOT part of the gate (scripts/check.sh only builds
# it): memory numbers depend on the Mac and its load, so they are reported,
# never checked.
#
# Builds ToteMemoryBenchmark in release mode (as the shipped helper),
# seeds a temp folder once with 10,000 clips (screenshots, long texts, file
# copies; see Sources/ToteMemoryBenchmark/Seeder.swift), then measures
# fresh processes over copies of it and prints, for each state, the median
# physical footprint (what Activity Monitor shows as "Memory"), the spread
# (highest minus lowest) and each run's number.
#
# Usage:  scripts/memory-benchmark.sh [--inspect <dir>] [--ocr-open | --text-open]
#   --inspect <dir>  one more run that keeps `footprint`, `vmmap --summary`
#                    and `heap -s` of the benchmark process at each state
#                    in <dir> (its own pid only; slower, not in the table)
# Env:    TOTE_BENCH_RUNS          measured runs (default 3)
#         TOTE_BENCH_RUN_TIMEOUT   seconds per process before it is killed
#                                  (default 900)
#
# It never reads or writes the real clipboard, sends no keys, registers no
# hotkeys and shows no window. The temp folder is removed at the end.

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

RUNS="${TOTE_BENCH_RUNS:-3}"
LIMIT="${TOTE_BENCH_RUN_TIMEOUT:-900}"
INSPECT=""
EXTRA=()
while [[ $# -gt 0 ]]; do
  if [[ $1 == --inspect && -n ${2:-} ]]; then
    INSPECT="$2"
    mkdir -p "$INSPECT"
    shift 2
  elif [[ $1 == --ocr-open || $1 == --text-open ]]; then
    # R14c: adds state p3o, OCR of 20 text-heavy screenshots while the
    # expanded view is open (--text-open: p3t, 20 short texts, no OCR).
    EXTRA+=("$1")
    shift
  else
    echo "usage: scripts/memory-benchmark.sh [--inspect <dir>] [--ocr-open | --text-open]" >&2
    exit 64
  fi
done
[[ $RUNS =~ ^[1-9][0-9]*$ && $LIMIT =~ ^[1-9][0-9]*$ ]] || {
  echo "TOTE_BENCH_RUNS and TOTE_BENCH_RUN_TIMEOUT must be positive whole numbers" >&2
  exit 64
}

# The seed and three run copies take about 1 GB; the release build more.
FREE_KB="$(df -k "${TMPDIR:-/tmp}" | awk 'NR == 2 { print $4 }')"
if ((FREE_KB < 2 * 1024 * 1024)); then
  echo "memory-benchmark: less than 2 GB free; not started" >&2
  exit 1
fi

# The same time limit as check.sh: the process and its children are killed.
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
    kill "KILL", -$pid;
    exit($status & 127 ? 128 + ($status & 127) : $status >> 8);
  ' "$limit" "$@" </dev/null
}

echo "memory-benchmark: building (release)"
with_limit 1800 swift build -c release --product ToteMemoryBenchmark >&2
BIN="$(swift build -c release --show-bin-path)/ToteMemoryBenchmark"

WORK="$(mktemp -d "${TMPDIR:-/tmp}/tote-memory-benchmark.XXXXXX")"
# `clean` removes only folders that hold the benchmark's own marker file;
# rmdir then removes the empty temp folder.
cleanup() {
  for folder in "$WORK"/seed "$WORK"/run-*; do
    [[ -d $folder ]] && "$BIN" clean "$folder"
  done
  rm -f "$WORK"/*.txt
  rmdir "$WORK" 2>/dev/null || echo "memory-benchmark: left $WORK" >&2
}
trap cleanup EXIT

echo "memory-benchmark: seeding 10,000 clips"
with_limit "$LIMIT" "$BIN" seed "$WORK/seed"

measure() {
  local name=$1
  shift
  # A clone on APFS: no copy of the blobs, and each run starts from the
  # same history.
  cp -c -R "$WORK/seed" "$WORK/$name"
  with_limit "$LIMIT" "$BIN" measure "$WORK/$name" "$@" >"$WORK/$name.txt"
  "$BIN" clean "$WORK/$name"
}

for ((run = 1; run <= RUNS; run++)); do
  echo "memory-benchmark: run $run of $RUNS"
  measure "run-$run" ${EXTRA[@]+"${EXTRA[@]}"}
done

node - "$WORK"/run-*.txt <<'NODE'
const fs = require("node:fs");
const runs = process.argv.slice(2).map((file) =>
  fs.readFileSync(file, "utf8").split("\n").filter((line) => line.startsWith("RESULT|"))
    .map((line) => {
      const [, id, label, ...fields] = line.split("|");
      const values = Object.fromEntries(fields.map((field) => field.split("=")).map(([k, v]) => [k, Number(v)]));
      return { id, label, ...values };
    }));
const mb = (bytes) => (bytes / 1048576).toFixed(1);
const median = (values) => {
  const sorted = [...values].sort((a, b) => a - b);
  const middle = Math.floor(sorted.length / 2);
  return sorted.length % 2 ? sorted[middle] : (sorted[middle - 1] + sorted[middle]) / 2;
};
const runHeads = runs.map((_, index) => `run ${index + 1}`);
console.log(`\nPhysical footprint in MB (Activity Monitor's "Memory"), ${runs.length} runs\n`);
console.log(`| state | median | spread | ${runHeads.join(" | ")} | peak so far | malloc in use | purgeable | cards | card text | thumbnails | file pictures |`);
console.log(`|---|---|---|${runHeads.map(() => "---").join("|")}|---|---|---|---|---|---|---|`);
for (const state of runs[0]) {
  const rows = runs.map((run) => run.find((row) => row.id === state.id));
  if (rows.some((row) => !row)) continue;
  const all = (key) => rows.map((row) => row[key]);
  const foot = all("footprint");
  const pictures = (count, bytes) => `${median(all(count))} (${mb(median(all(bytes)))} MB)`;
  console.log(
    `| ${state.id} ${state.label} | ${mb(median(foot))} | ${mb(Math.max(...foot) - Math.min(...foot))} ` +
      `| ${foot.map(mb).join(" | ")} | ${mb(median(all("peak").map((v) => v || 0)))} | ${mb(median(all("malloc")))} | ${mb(median(all("purgeable") .map((v) => v || 0)))} | ${median(all("cards"))} ` +
      `| ${mb(median(all("cardText")))} | ${pictures("thumbnails", "thumbnailBytes")} ` +
      `| ${pictures("filePictures", "filePictureBytes")} |`);
}
NODE

if [[ -n $INSPECT ]]; then
  echo "memory-benchmark: inspect run (footprint, vmmap, heap) into $INSPECT"
  measure "run-inspect" --inspect "$INSPECT" ${EXTRA[@]+"${EXTRA[@]}"}
  cp "$WORK/run-inspect.txt" "$INSPECT/results.txt"
fi
