#!/usr/bin/env bash
# Clipboard privacy probe for each new macOS (beta or release). BUILD_PLAN.md
# S17, RESEARCH.md section 6.
#
# Apple has said since macOS 15.4 that apps will need permission to read the
# clipboard in the background. When that is enforced, an app that has never
# shown the alert reports NSPasteboard.general.accessBehavior == .default.
# Today every app reports .alwaysAllow. This script builds a fresh app (a new
# bundle id each run, so macOS has never seen it), launches it through
# LaunchServices (so macOS judges the app itself, not Terminal), and prints
# what it reports.
#
# It reads only accessBehavior: never clipboard types or content, so it never
# shows the alert. It does talk to the real general pasteboard, so run it by
# hand on the Mac you want to check, not in CI or from an agent.
#
# Usage:
#   scripts/pasteboard-probe.sh               build, launch, report
#   scripts/pasteboard-probe.sh --build-only  build and sign only (safe
#                                             anywhere; reads nothing)
#
# The app is built in a new folder under $TMPDIR, which macOS clears; the
# script prints the path and does not delete it.
#
# Exit status:
#   0  alwaysAllow: not enforced. Tote reads copies as it does today.
#   2  default: ENFORCED. Tote's S17 handling is now live; follow the steps
#      printed below.
#   3  any other value (ask, alwaysDeny, unknown, unavailable): read the
#      output and check by hand.
#   1  the probe could not build or run (for example the 30 s limit hit).

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SOURCE="$ROOT/scripts/pasteboard-probe/PasteboardProbe.swift"
LIMIT=30

build_only=false
for arg in "$@"; do
  case "$arg" in
    --build-only) build_only=true ;;
    *)
      echo "unknown option: $arg" >&2
      exit 1
      ;;
  esac
done

tmp="${TMPDIR:-/tmp}"
work="$(mktemp -d "${tmp%/}/tote-pasteboard-probe.XXXXXX")"

# A new bundle id every run: macOS keeps the privacy choice per app, so a
# reused id would report the choice made on an earlier run.
stamp="$(date +%Y%m%d%H%M%S)$$"
bundle_id="build.sully.tote.pasteboard-probe.p$stamp"
app="$work/ToteProbe$stamp.app"
mkdir -p "$app/Contents/MacOS"

cat >"$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>$bundle_id</string>
  <key>CFBundleName</key><string>ToteProbe</string>
  <key>CFBundleExecutable</key><string>PasteboardProbe</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
</dict>
</plist>
PLIST

# Runs a command under a time limit, as scripts/check.sh does (macOS has no
# `timeout` on every Mac; perl ships with macOS). Exit 124 = limit hit.
with_limit() {
  local limit=$1
  shift
  perl -e '
    my $limit = shift @ARGV;
    my $pid = fork();
    die "fork: $!\n" unless defined $pid;
    if ($pid == 0) { setpgrp(0, 0); exec { $ARGV[0] } @ARGV or die "exec $ARGV[0]: $!\n"; }
    $SIG{ALRM} = sub { print STDERR "timed out after ${limit}s\n"; kill "KILL", -$pid; exit 124; };
    alarm $limit;
    waitpid($pid, 0);
    exit($? & 127 ? 128 + ($? & 127) : $? >> 8);
  ' "$limit" "$@" </dev/null
}

echo "macOS $(sw_vers -productVersion) ($(sw_vers -buildVersion))"
with_limit 300 xcrun swiftc -O -swift-version 6 -target "$(uname -m)-apple-macos14.0" \
  -o "$app/Contents/MacOS/PasteboardProbe" "$SOURCE" -framework AppKit
with_limit 60 codesign --force --sign - "$app" >/dev/null 2>&1
echo "built $bundle_id (ad-hoc signed) at $app"

if [[ $build_only == true ]]; then
  echo "--build-only: not launched, nothing read"
  exit 0
fi

out="$work/result.txt"
# -n: a new instance; -W: wait until it quits. LaunchServices starts it, so
# macOS judges the probe app itself, not Terminal (RESEARCH.md section 7: a
# child process gets its parent's permissions).
if ! with_limit "$LIMIT" open -n -W "$app" --args "$out"; then
  echo "FAIL: the probe app did not finish within ${LIMIT}s" >&2
  exit 1
fi
if [[ ! -s $out ]]; then
  echo "FAIL: the probe app wrote no result" >&2
  exit 1
fi
result="$(tr -d '\n' <"$out")"
echo "accessBehavior of a fresh app: $result"

case "$result" in
  alwaysAllow)
    echo "Not enforced. Nothing to do."
    exit 0
    ;;
  default)
    cat <<'TEXT'
ENFORCED: a fresh app is no longer allowed to read the clipboard.
Next steps:
  1. Update RESEARCH.md section 6 with this macOS version and build.
  2. Run the S17 manual checklist (run/slices/S17.md) on this Mac.
  3. Check which app the grant goes to when Tote runs inside the host
     (decision 26: probably the host).
TEXT
    exit 2
    ;;
  *)
    echo "Unexpected value. Check by hand and update RESEARCH.md section 6."
    exit 3
    ;;
esac
