# Releasing Tote

How an agent cuts a release from start to finish. A release has two
artifacts that always share one version number:

- the npm client `@sully-build/tote`, published to npmjs.com;
- `ToteHelper-<version>.zip` and its `.sha256`, attached to the GitHub
  Release `v<version>`.

Two steps are **permanent**: a pushed `v*` tag cannot be moved or deleted
(the "Protect release tags" ruleset), and an npm version number can never be
published twice. Every check runs before those two steps, and a mistake
found after them is fixed by releasing the next patch version.

## Inputs

- **Version.** Use the version the user gave. If none, propose the next one
  by [SemVer](https://semver.org) from the changes since the last tag
  (`git log v<last>..main --oneline`) and ask the user to confirm it.
- **Two logins**, both owned by the maintainer:
  - GitHub: the maintainer account that owns `Sully-Build/tote` (today
    `sulaimanh`). See [Maintainer machine](#maintainer-machine).
  - npm: `npm whoami` prints an owner of the `sully-build` org
    (`npm org ls sully-build`). If not logged in, ask the user to run
    `! npm login`.

Done when the version is confirmed and both logins check out.

## Steps

### 1. Start from a clean, current `main`

In the main repo (not a worktree): `git switch main`, `git pull --ff-only`,
and `git status` shows no changes. Every item meant for this release is
merged.

Done when `main` equals `origin/main` and the tree is clean.

### 2. Set the version

Change the version in every place that must match:

- `npm/package.json` and `npm/package-lock.json` (both `version` fields at
  the top of the lockfile);
- `Tote.version` in `Sources/ToteCore/Tote.swift`;
- the `../npm` entry in `example/package-lock.json`.

`ToteVersionTests` fails if any of them differ. The protocol version
(`ToteProtocol.version`) is separate: change it only when the message
schema changed in a way older hosts cannot read.

Done when `git grep -n '<old version>'` finds no stale copy in those files.

### 3. Write the changelog

Add a `## <version>` section at the top of `CHANGELOG.md`, in the same shape
as the sections below it: what changed for host apps, any new permission a
user will see, and the requirements line (today: Apple silicon Macs, M1 or
later, macOS 14 or later). Base it on `git log v<last>..main` and the item
notes, not on memory.

Done when every merged change a host or user would notice is in the section.

### 4. Commit and pass the gate

Commit steps 2 and 3 as `Release <version>` with the repo's configured
identity, then run:

```
timeout -s KILL 300 swift package clean
timeout -s KILL 1800 scripts/check.sh
```

The clean build is required: incremental builds have produced stale test
objects and crashes that a clean build does not have. If `check.sh` fails
only in `VisionTextRecognizerTests` with `e5rtError`, run it once more.

Done when `check.sh` prints PASSED on the release commit.

### 5. Push `main`

Push the release commit to `origin main` (see
[Maintainer machine](#maintainer-machine) for the push command).

Done when `git status -sb` shows `main...origin/main` with nothing ahead.

### 6. Build the release files

```
timeout -s KILL 1800 scripts/release.sh
```

It builds a release `ToteHelper.app` (ad hoc signed; hosts sign it with
their own certificate), zips it, writes the `.sha256`, and packs the npm
tarball, all into `build/release/`. It stops on a dirty tree or a version
mismatch. Never set `TOTE_RELEASE_ALLOW_DIRTY` for a real release.

Then, in `build/release/`:

- `shasum -a 256 -c ToteHelper-<version>.zip.sha256` prints `OK`;
- `tar tzf sully-build-tote-<version>.tgz` lists only `LICENSE`,
  `README.md`, `package.json` and `dist/*.js`, `dist/*.d.ts`;
- `tar xzOf sully-build-tote-<version>.tgz package/package.json` shows the
  new version.

The zip is not byte-reproducible: each run gives a new checksum. Upload the
zip and the `.sha256` from this one run, and do not run `release.sh` again
before step 8.

Done when all three checks pass.

### 7. Tag and push the tag (permanent)

```
git tag -a v<version> -m "Tote <version>" HEAD
```

Check `git rev-parse v<version>^{commit}` equals `origin/main`, then push
the tag to `origin`.

Done when `git ls-remote origin refs/tags/v<version>` shows the tag.

### 8. Create the GitHub Release

Release notes are the changelog section from step 3 plus a "Helper
download" part with the zip's SHA-256, the `shasum -a 256 -c` check, and a
line that hosts must sign the app with their own certificate. Write them to
a file in the scratch folder, then:

```
gh release create v<version> -R Sully-Build/tote --title "Tote <version>" \
  --notes-file <notes file> --verify-tag \
  build/release/ToteHelper-<version>.zip \
  build/release/ToteHelper-<version>.zip.sha256
```

Done when `gh release view v<version> -R Sully-Build/tote` shows both
assets, not a draft, not a prerelease.

### 9. Publish to npm (permanent)

The npm account uses two-factor codes, so the publish needs the user's
current 6-digit code. Ask the user for it, then run at once (codes last
about 30 seconds):

```
cd build/release && npm publish sully-build-tote-<version>.tgz --access public --otp=<code>
```

Publish the tested `.tgz`, not the `npm/` folder, so the published files are
the ones step 6 checked. If npm says `EOTP` or the code expired, ask for a
new code and run again.

Done when npm prints `+ @sully-build/tote@<version>`.

### 10. Verify and report

npm can take a few minutes to show a new version. Poll
`npm view @sully-build/tote version dist.shasum` until it returns, then
check:

- `version` is the new version;
- `dist.shasum` equals the `shasum` npm printed in step 9.

Report to the user: the version, the release URL, the zip SHA-256, the npm
`dist.shasum`, and the `main` commit the tag points to.

Done when both checks pass and the report is sent.

## Maintainer machine

On the maintainer's Mac the shell's `GH_TOKEN` belongs to a different
(work) account. Tote must use only the maintainer account, so pass its
token explicitly and store no credential:

```
T=$(env -u GH_TOKEN gh auth token -u sulaimanh)
GH_TOKEN="$T" gh ...                       # every gh command
git -c credential.helper= \
    -c 'credential.helper=!f() { echo username=sulaimanh; echo "password=$(env -u GH_TOKEN gh auth token -u sulaimanh)"; }; f' \
    push origin <ref>                      # every push
```

Commits use the repo's configured identity (`git config user.email`);
never change it. The `main` ruleset requires pull requests from everyone
except repository admins; the maintainer account is an admin, so the direct
push in step 5 is allowed. The repo runs no GitHub Actions: `check.sh` on
this Mac is the only gate.
