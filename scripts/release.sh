#!/usr/bin/env bash
# Prepares the files of one Tote release in build/release/ (REL1). It never
# publishes: no `npm publish`, no `git push`, no GitHub Release. A person
# uploads the files by hand after checking them.
#
# Usage:  scripts/release.sh
# Env:    TOTE_SIGN_IDENTITY   passed to build-helper-app.sh (default "-":
#                              ad hoc). Hosts re-sign the helper with their
#                              own certificate (DESIGN.md 9), so the release
#                              zip stays ad hoc signed.
#
# Writes, for the version in npm/package.json:
#   build/release/ToteHelper.app                 the bundle that was zipped
#   build/release/ToteHelper-<v>.zip             the GitHub Release asset
#   build/release/ToteHelper-<v>.zip.sha256      its checksum, `shasum -c` form
#   build/release/sully-build-tote-<v>.tgz       the npm package, as published
#
# The folder is emptied first, so no file of an older release is left next
# to the new ones and uploaded by mistake.

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

OUT="$ROOT/build/release"
VERSION="$(node -p 'require("./npm/package.json").version')"

# A release whose helper says one version in `hello` and another in its
# Info.plist cannot be told apart from a mixed install. The Swift test
# ToteVersionTests checks this too; this stops a release made without the gate.
grep -q "public static let version = \"$VERSION\"" Sources/ToteCore/Tote.swift || {
  echo "Tote.version in Sources/ToteCore/Tote.swift is not $VERSION (npm/package.json)" >&2
  exit 1
}

if [[ -n "$(git status --porcelain 2>/dev/null)" ]]; then
  echo "warning: the working tree has uncommitted changes; they are in this build" >&2
fi

if [[ -d "$OUT" ]]; then rm -r "$OUT"; fi
mkdir -p "$OUT"

# --- helper -------------------------------------------------------------------
APP="$(TOTE_HELPER_CONFIG=release scripts/build-helper-app.sh "$OUT" | tail -n 1)"
ZIP="$OUT/ToteHelper-$VERSION.zip"
# ditto keeps the bundle's symlinks, permissions and signature; zip(1) can
# break a signed bundle.
ditto -c -k --keepParent "$APP" "$ZIP"
# The checksum file names the zip without a folder, so a host runs
# `shasum -a 256 -c ToteHelper-<v>.zip.sha256` next to the download.
(cd "$OUT" && shasum -a 256 "ToteHelper-$VERSION.zip" >"ToteHelper-$VERSION.zip.sha256")

# --- npm package ----------------------------------------------------------------
# `files` in npm/package.json packs only dist/, so dist/ must be built now;
# without it npm packs a package with no code. The build empties dist/ first.
if [[ ! -d npm/node_modules ]]; then npm --prefix npm ci --no-audit --no-fund >&2; fi
npm --prefix npm run build >&2
TGZ_NAME="$(cd npm && npm pack --pack-destination "$OUT" 2>/dev/null | tail -n 1)"
TGZ="$OUT/$TGZ_NAME"
[[ -f $TGZ ]] || {
  echo "npm pack did not write $TGZ" >&2
  exit 1
}

echo ""
echo "Tote $VERSION release files (nothing was published):"
echo "  helper app: $APP"
echo "  helper zip: $ZIP"
echo "  checksum:   $ZIP.sha256"
echo "              $(cut -d ' ' -f 1 "$ZIP.sha256")"
echo "  npm:        $TGZ"
