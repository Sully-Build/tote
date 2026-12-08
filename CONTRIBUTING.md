# Contributing to Tote

Thank you for your help. Please read this page and `AGENTS.md` before you
start. `DESIGN.md` holds the product decisions. `AGENTS.md` holds the rules
for the code.

By taking part, you agree to follow the [Code of Conduct](CODE_OF_CONDUCT.md).
To report a security problem, follow [SECURITY.md](SECURITY.md). Do not use a
public issue for that.

## What you need

- macOS 14 (Sonoma) or newer.
- Xcode 26 (Swift 6.2). `Package.swift` uses swift-tools-version 6.2.
- Node 22.18 or newer (the `engines` field of `npm/package.json`).

## The one gate

Run this before every PR:

```
scripts/check.sh
```

It runs the Swift format check, the build, the Swift tests, the helper smoke
test, the npm type check and tests, and the protocol checks. It must pass.
There is no CI. This local run is the only gate.

## How we work

- Write the failing test first, then the code.
- All logic lives in `ToteCore`. `ToteUI` only draws state and sends intents.
- System access (pasteboard, workspace, keyboard events, file system, clock)
  goes behind a protocol. Tests use a fake. No test touches the real
  clipboard, screen or keyboard.
- Every message between the helper and the npm client is defined in
  `protocol/tote.schema.json`. Change the schema, run
  `npm run protocol:generate` and commit both outputs.
- Large data never crosses stdio. Use file paths.
- Never store, log or send items with the concealed, transient or
  auto-generated pasteboard types. Never put clipboard content in logs.
- Swift 6 with strict concurrency, `swift-format` default config. TypeScript
  strict, Prettier defaults.

## Licence rules

- Everything in this repo is MIT. Every new file may be published.
- Never copy code from GPL projects, for example Boring Notch, CopyQ, Ditto
  or espanso. Never copy code from a repo whose licence you have not
  confirmed. You may read them for ideas.
- You may adapt MIT code with credit in the file header. Examples are
  DynamicNotchKit, NotchDrop and Maccy.
- A new dependency must be MIT, BSD, Apache-2.0 or ISC. Name it and its
  licence in the PR.
- Do not copy the visuals, assets, names or text of other products.

## Snapshots

- Every visible `ToteUI` state has a snapshot test.
- References are kept per macOS major version in
  `Tests/ToteUITests/__Snapshots__/macOS-<major>/<TestFile>/`. A test
  compares only with the folder for the macOS it runs on.
- Use `assertToteSnapshot`, never `assertSnapshot`.
- To record new references, run
  `TOTE_RECORD_SNAPSHOTS=1 swift test --filter ToteUITests`. This writes only
  the missing references, and that run fails on purpose. Run it again without
  the variable to check. The gate never sets the variable.
- To re-record a changed image on purpose, delete it first.
- A snapshot that changes by accident is a failure. Do not re-record it.
- A new snapshot test needs a reference in every macOS folder. To record for
  another macOS, run the same command on a Mac with that macOS.

## Send a pull request

- One change per PR. Keep it small enough to review in one sitting.
- Fill in the PR template.
- Some things a test cannot check: real paste into another app, hotkeys,
  notch position on real hardware, drag-out. Add a short manual checklist to
  the PR and say plainly which items you did not run.
- If the design or the plan is unclear, say so in the PR or in an issue. Do
  not decide product questions alone.
