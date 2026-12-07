# Tote

Tote is a clipboard and screenshot history for macOS that opens from the
MacBook notch. It is a library: a native Swift helper plus a thin npm client
(`@sully-build/tote`) that a host app embeds. Sully is the first host.

Status: in development. Nothing is released yet.

## Read first

- `DESIGN.md`: what Tote is and every product decision.
- `AGENTS.md`: how the code is written, and the commands.
- `BUILD_PLAN.md`: the order of work.

## Requirements

- macOS 14 or later to run. Xcode 26 (Swift 6.2) to build.
- Node 22.18 or later for the npm client.

## Check

```
scripts/check.sh
```

This is the one gate. It runs the Swift lint, build and tests, the npm type
check and tests, and the protocol check. CI runs the same script.

## Licence

MIT. See `LICENSE`.
