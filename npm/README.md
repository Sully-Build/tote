# @sully-build/tote

Tote is a clipboard and screenshot history for macOS that opens from the
MacBook notch. You embed it in your own app (for example an Electron app).

This package is the thin client. It starts, stops and restarts the native
helper (`ToteHelper.app`), sends settings, reads status and relays events.
It has no native dependencies and holds no clipboard logic. The helper does
the work: capture, storage, search, OCR, paste, hotkeys and the notch.

You need both parts, from the same release.

## Requirements

- Apple silicon Macs (M1 or later), macOS 14 (Sonoma) or later, on the
  user's Mac. The helper does not run on Intel Macs.
- Node 22.18 or later (Electron's main process is fine).

## Install

1. Add the client, at the version of the helper you ship:

   ```
   VERSION=0.1.0
   npm install "@sully-build/tote@$VERSION"
   ```

2. Download the helper for the same version from the GitHub Release
   `v$VERSION`: https://github.com/Sully-Build/tote/releases

   ```
   BASE=https://github.com/Sully-Build/tote/releases/download/v$VERSION
   curl -LO "$BASE/ToteHelper-$VERSION.zip"
   curl -LO "$BASE/ToteHelper-$VERSION.zip.sha256"
   ```

3. Verify the checksum. Stop if this does not print `OK`:

   ```
   shasum -a 256 -c "ToteHelper-$VERSION.zip.sha256"
   ```

4. Unzip it with `ditto`, which keeps the bundle intact:

   ```
   ditto -x -k "ToteHelper-$VERSION.zip" .
   ```

5. Sign the helper with your own Developer ID certificate, then ship it in
   your app's resources (with electron-builder: `extraResources`) and
   notarize your app as usual. The release zip is only ad hoc signed.

   ```
   codesign --force --options runtime --timestamp \
     --sign "Developer ID Application: Your Name (TEAMID)" ToteHelper.app
   codesign --verify --strict ToteHelper.app
   ```

   If your packager signs nested code for you, check afterwards that the
   helper carries your identity: `codesign -dv ToteHelper.app`.

## Use

```ts
import path from "node:path";
import { startTote } from "@sully-build/tote";

const tote = startTote({
  helperPath: path.join(process.resourcesPath, "ToteHelper.app"),
  dataDir: path.join(app.getPath("userData"), "tote"),
  settings: savedToteSettings,
});

tote.on("status", (status) => {
  // Permissions, clip count and shortcut clashes for your settings screen.
});
tote.on("error", ({ code, message }) => {
  // For your logs. `message` never holds clipboard content.
});

// When your app quits:
await tote.stop();
```

The helper captures nothing until it gets its first settings. On the first
run, read the defaults and send them back:

```ts
await tote.setSettings(await tote.getSettings());
```

The full guide (settings, host actions, permissions, the data folder,
crashes and restarts, the stdio protocol) is in the
[Tote README](https://github.com/Sully-Build/tote#readme).

## Licence

MIT. See `LICENSE`.
