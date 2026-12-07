#!/usr/bin/env bash
# Builds ToteHelper.app, the bundle a host ships and starts as a child process
# (BUILD_PLAN.md S7, DESIGN.md section 5). LSUIElement keeps it out of the
# Dock and the app switcher; the bundle id stays the same across releases so
# macOS keeps the permissions a user granted.
#
# Usage:  scripts/build-helper-app.sh [out-dir]      (default: build/)
# Env:    TOTE_HELPER_CONFIG   release (default) or debug
#         TOTE_SIGN_IDENTITY   codesign identity (default "-": ad hoc). The
#                              host re-signs the bundle with its own
#                              certificate when it ships it (DESIGN.md 9).
#
# Prints the absolute path of the bundle on its last line.

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

CONFIG="${TOTE_HELPER_CONFIG:-release}"
OUT="${1:-$ROOT/build}"
IDENTITY="${TOTE_SIGN_IDENTITY:--}"
[[ $CONFIG == release || $CONFIG == debug ]] || {
  echo "TOTE_HELPER_CONFIG must be release or debug (got '$CONFIG')" >&2
  exit 64
}

# The bundle version follows the npm package, which is kept in step with
# Tote.version in ToteCore.
VERSION="$(node -p 'require("./npm/package.json").version')"

swift build -c "$CONFIG" --product ToteHelper >&2
BIN="$(swift build -c "$CONFIG" --show-bin-path)/ToteHelper"

mkdir -p "$OUT"
APP="$(cd "$OUT" && pwd)/ToteHelper.app"
# Start from an empty bundle so no file from an older build is signed in.
if [[ -d "$APP" ]]; then rm -r "$APP"; fi
mkdir -p "$APP/Contents/MacOS"
cp "$BIN" "$APP/Contents/MacOS/ToteHelper"
sed "s/@VERSION@/$VERSION/g" Sources/ToteHelper/Info.plist >"$APP/Contents/Info.plist"
printf 'APPL????' >"$APP/Contents/PkgInfo"
plutil -lint "$APP/Contents/Info.plist" >&2

codesign --force --options runtime --timestamp=none --sign "$IDENTITY" "$APP" >&2
codesign --verify --strict "$APP" >&2

echo "$APP"
