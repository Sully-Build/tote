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
#         TOTE_RELEASE_ALLOW_DIRTY=1   build from uncommitted changes, for a
#                              trial run only: the summary says NOT FOR
#                              RELEASE. Without it a dirty tree stops here.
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

# A release must be built from a commit. With uncommitted changes the zip
# and the tarball hold code that no tag points to, so the checksum proves
# nothing about the tagged source. build/ and npm/dist/ are git-ignored, so
# this script's own output never makes the tree dirty.
TRIAL=0
DIRTY="$(git status --porcelain)" || {
  echo "release.sh: cannot read git status; run it in a git checkout" >&2
  exit 1
}
if [[ -n $DIRTY ]]; then
  if [[ ${TOTE_RELEASE_ALLOW_DIRTY:-} == 1 ]]; then
    TRIAL=1
    echo "release.sh: uncommitted changes, TOTE_RELEASE_ALLOW_DIRTY=1: trial run, NOT FOR RELEASE" >&2
  else
    echo "release.sh: STOPPED. The working tree has uncommitted changes:" >&2
    echo "$DIRTY" >&2
    echo "Commit them first. For a trial run only, set TOTE_RELEASE_ALLOW_DIRTY=1." >&2
    exit 1
  fi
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
# `npm pack` runs the package's prepack script, which empties and builds
# dist/, so the tarball never holds stale or missing code. prepack sends the
# build's output to stderr; any other text on stdout before the JSON is
# skipped.
if [[ ! -d npm/node_modules ]]; then npm --prefix npm ci --no-audit --no-fund >&2; fi
TGZ_NAME="$(cd npm && npm pack --json --pack-destination "$OUT" |
  node -e 'const s = require("node:fs").readFileSync(0, "utf8");
    process.stdout.write(JSON.parse(s.slice(Math.max(0, s.search(/^\[/m))))[0].filename)')"
TGZ="$OUT/$TGZ_NAME"
[[ -f $TGZ ]] || {
  echo "npm pack did not write $TGZ" >&2
  exit 1
}

echo ""
if [[ $TRIAL == 1 ]]; then
  echo "NOT FOR RELEASE: built from a working tree with uncommitted changes."
fi
echo "Tote $VERSION release files (nothing was published):"
echo "  helper app: $APP"
echo "  helper zip: $ZIP"
echo "  checksum:   $ZIP.sha256"
echo "              $(cut -d ' ' -f 1 "$ZIP.sha256")"
echo "  npm:        $TGZ"
if [[ $TRIAL == 1 ]]; then
  echo "NOT FOR RELEASE: do not upload these files."
fi
