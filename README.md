# Tote

Tote is a clipboard and screenshot history for macOS that opens from the
MacBook notch. It is a library that you embed in your own app (for example an
Electron app). It is not an app on its own.

Tote has two parts:

- **ToteHelper.app**: a native Swift helper. It does everything: clipboard
  capture, rules, storage, search, OCR, paste, hotkeys and the notch UI.
  Your app ships it and starts it as a child process.
- **`@sully-build/tote`**: a thin TypeScript client with no native
  dependencies. It starts, stops and restarts the helper, sends settings,
  reads status and relays events.

```
your app (Node / Electron main process)
  └─ @sully-build/tote          start, stop, settings, status, events
       │  stdin / stdout: one JSON message per line
       ▼
     ToteHelper.app             capture, store, search, OCR, notch, paste
       └─ <dataDir>/            history database, image and file data
```

Latest release: 0.1.0. See `CHANGELOG.md`.

## Requirements

- Apple silicon Macs (M1 or later), macOS 14 (Sonoma) or later, on the
  user's Mac. The helper is built for arm64 only; it does not run on Intel
  Macs.
- Node 22.18 or later for the client.
- Xcode 26 (Swift 6.2), only to build the helper from source.

## Install

Each release has two parts with the same version. Use both from the same
release.

1. **The client**, from npm, at the version of the helper you ship:

   ```
   VERSION=0.1.0
   npm install "@sully-build/tote@$VERSION"
   ```

2. **The helper**, from the GitHub Release `v<version>` on
   https://github.com/Sully-Build/tote/releases. Download the zip and its
   checksum file:

   ```
   BASE=https://github.com/Sully-Build/tote/releases/download/v$VERSION
   curl -LO "$BASE/ToteHelper-$VERSION.zip"
   curl -LO "$BASE/ToteHelper-$VERSION.zip.sha256"
   ```

3. **Verify the checksum.** Stop if this does not print `OK`:

   ```
   shasum -a 256 -c "ToteHelper-$VERSION.zip.sha256"
   ```

4. **Unzip** with `ditto`, which keeps the bundle intact:

   ```
   ditto -x -k "ToteHelper-$VERSION.zip" .
   ```

5. **Sign it with your own certificate.** The release zip is only ad hoc
   signed. Sign `ToteHelper.app` with your Developer ID, keep the hardened
   runtime, and notarize your app as usual:

   ```
   codesign --force --options runtime --timestamp \
     --sign "Developer ID Application: Your Name (TEAMID)" ToteHelper.app
   codesign --verify --strict ToteHelper.app
   ```

   If your packager signs nested code for you, check afterwards that the
   helper carries your identity: `codesign -dv ToteHelper.app`.

6. Ship `ToteHelper.app` in your app's resources (see the next section) and
   start it with `startTote` (section 2).

## 1. Build and ship the helper

To build the helper from source instead of downloading it:

```
scripts/build-helper-app.sh build/
```

This builds a release `ToteHelper.app` into `build/` and prints its path on
the last line. The bundle has:

- The bundle id `com.sully-build.tote.helper`. Keep it the same in every
  release: macOS ties the permissions a user grants to it.
- `LSUIElement`: no Dock icon, no entry in the app switcher.
- An ad hoc signature, with the hardened runtime.

Your app ships the helper and signs it:

1. Put `ToteHelper.app` in your app's resources. With electron-builder, add
   it under `extraResources`.
2. Sign it with your own certificate, with the rest of your app, and
   notarize your app as usual. To sign at build time instead, set
   `TOTE_SIGN_IDENTITY` for the build script.

The helper never takes focus from the app in front. It runs only while your
app runs.

## 2. Start Tote from your app

Start Tote once, in your main process:

```ts
import path from "node:path";
import { startTote } from "@sully-build/tote";

const tote = startTote({
  // The .app (its Contents/MacOS/ToteHelper is run), or the executable.
  helperPath: path.join(process.resourcesPath, "ToteHelper.app"),
  // An absolute path. Tote keeps its history here.
  dataDir: path.join(app.getPath("userData"), "tote"),
  // The settings the user saved in your app. See "3. What your app must send".
  settings: savedToteSettings,
  // Optional: commands the notch offers on clips.
  actions: [
    // Also a button on each card (an SF Symbol; the label is its tooltip).
    { id: "send-to-chat", label: "Send to chat", types: ["any"], symbol: "bubble.left", cardButton: true },
    { id: "quick-note", label: "Quick note", types: ["text", "image"] },
  ],
  // Optional: categories the user starts with. See "Default categories".
  defaultCategories: [{ id: "prompts", name: "Prompts", color: "purple" }],
});

tote.on("action", ({ id, clip }) => {
  // The user picked one of your actions on a clip. Route it in your app.
});
tote.on("status", (status) => {
  // Show permissions, counts and shortcut clashes in your settings screen.
});
tote.on("error", ({ code, message }) => {
  // For your logs. `message` never holds clipboard content.
});
```

Stop Tote when your app quits, before it exits:

```ts
app.on("before-quit", (event) => {
  event.preventDefault();
  tote.stop().finally(() => app.exit());
});
```

`stop()` closes the helper's stdin, waits 2 s, then sends SIGTERM, waits
2 s, then sends SIGKILL. If your app crashes, the helper sees its stdin
close and exits on its own. It never outlives your app.

## 3. What your app must send

- **Settings, at every start.** The helper captures nothing until it gets
  its first settings. This is on purpose: the user may have paused Tote,
  and a copy taken with the default settings in that moment would break
  the pause. Pass the user's saved settings as `settings` in `startTote`.
  The client sends them again after every restart.
- **If you have no saved settings yet** (the first run), read the defaults
  and send them back to start capture:

  ```ts
  const settings = await tote.getSettings();
  await tote.setSettings(settings);
  ```

  Then save what `setSettings` returns. The retention sweep also waits for
  the first settings, so an app that keeps 90 days never loses clips to the
  30-day default.
- **The complete settings every time.** `setSettings` replaces all
  settings. Read them with `getSettings()`, change a field, and send them
  all back.
- **Actions, if you have any.** `actions` is optional. The client sends
  them after every start, before the settings.
- **Default categories, if you have any.** `defaultCategories` is
  optional. The client sends them after every start, after the actions.

## Settings

Your app owns the settings screen. Build it with your own components over
`getSettings()`, `setSettings()` and `status()`. Tote has no settings UI of
its own.

| Field | Values | What it does |
|---|---|---|
| `paused` | boolean | Copies made while paused are not stored. |
| `retention` | `days7`, `days15`, `days30`, `days90`, `forever` | How long clips are kept. Pinned and favourite clips are kept forever. Default: `days30`. |
| `maxItemSizeMB` | 1 to 250, or absent | The largest copy that is stored. Absent: no limit. |
| `ignoredApps` | bundle ids | Copies from these apps are never stored. |
| `skippedTypes` | pasteboard types (UTIs) | Never stored, on top of the built-in list. |
| `skipSecrets` | boolean | Tote's own secret checks: a copy, drop or text capture whose text looks like a card number, a private key, an API key or token, or a `.env` password is not stored. Absent or `true`: on. `false`: off. Copies an app marks private (concealed, transient or auto-generated types) and password manager copies are never stored, whatever this says. |
| `clickAction` | `paste`, `copy` | What a click on a card does. |
| `screens` | a list of `{ screenId, mode }` | Per screen: `notch`, `pill` or `off`. `screenId` is the display UUID. A screen that is not listed shows the notch if it has one, else a pill. |
| `shortcuts` | `{ openNotch, pasteRecent }` | Absent: Cmd+Shift+V opens the notch, and Ctrl+Cmd+1 to 0 paste the last 10 clips. Your own `openNotch` replaces Cmd+Shift+V. The open shortcut only opens; it never closes the notch. A shortcut left out of the object is off. Each one must hold Command, Control or Option. While Tote runs, Cmd+Shift+V no longer does "Paste and Match Style" in apps that use it (Slack, Google Docs and many web apps). |
| `screenshotHistory` | boolean | Stores each screenshot that macOS saves to its screenshot folder. On by default (absent is on). That folder is often the Desktop, so at its first settings the helper reads the folder once and macOS asks the user for access then, at start. `status().helper.screenshotAccess` gives the answer. `false`: the helper never reads the folder. |
| `theme` | `{ accent, fontFamily, cornerRadius }` | Your app's look in the notch: an accent `#rrggbb`, an installed font family, a card radius of 0 to 32 pt. |

The client checks settings against the schema before they cross stdio, and
rejects bad ones at once (`badSettings`). The helper can also refuse
settings that match the schema (for example `maxItemSizeMB: 0`, or a
shortcut with no modifier key). Then it keeps the settings it had.

## Status and events

`tote.status()` returns `{ state, helper }`:

- `state`: `starting`, `running`, `restarting` or `stopped`.
- `helper`: the helper's last status, or `null` while it is not running:
  - `clipCount`: the number of clips in the history.
  - `permissions`: `accessibility` and `screenRecording`, each `granted` or
    `notGranted`.
  - `needsAccessibility`: `true` after the user asked Tote to paste and it
    could only copy. Point the user to your Grant button.
  - `shortcuts`: `on`, `off` or `clash` for each shortcut. `clash` means
    another app uses that key combination; ask the user to pick another.
  - `pasteboardAccess`: macOS clipboard privacy. No macOS enforces it yet,
    so today the state is always `allowed`. If it becomes `needsAccess`,
    show a button that calls `tote.requestPasteboardAccess()`, on the
    user's click only.
  - `screenshotAccess`: whether macOS lets Tote read the screenshot folder:
    `{ state, folder }`. `state` is `notNeeded` (screenshot history is off),
    `notAsked` (no answer yet; the macOS prompt may be open), `granted` or
    `denied`. `folder` is the folder's path; it holds the user's account
    name (`/Users/<name>/Desktop`), so show it but never send it in
    telemetry or crash reports. When it is `denied`, show for example
    "Screenshot history needs access to Desktop" and send the user to
    System Settings > Privacy & Security > Files and Folders. Tote does not
    ask again on its own. It reads the folder again when screenshot history
    is turned off and on, at its next start, or when you send settings
    again (for example when your settings page opens; while denied, at most
    once every 10 minutes); a grant then clears `denied`.

Events:

- `status`: the status changed.
- `action`: the user picked one of your actions on a clip. `clip` has `id`,
  `kind`, `text` (cut to 16,384 UTF-16 units), `paths`, `sourceApp` and
  `tags` (auto-tags such as `error`, `stackTrace`, `terminalOutput`; empty
  when there are none).
  Images and files come as paths, never as bytes. An image is a file under
  `<dataDir>/exports/`, kept about a day; copy it if you need it longer.
- `error`: `{ code, message }`. Codes from the helper: `badMessage`,
  `badSettings`, `internal`. Codes from the client: `helperExited`,
  `helperFailedToStart`, `helperTimedOut`, `protocolMismatch`,
  `badHelperOutput`, `timedOut`, `stopped`, `badOptions`.

## Host actions

Each action is `{ id, label, types }`, plus optional `symbol` and
`cardButton`. `types` lists the clip kinds the action shows on (`text`,
`link`, `image`, `file`, `color`, `code`, `json`), or `any`. Limits: at
most 12 actions; ids unique and at most 100 characters; labels not empty
and at most 40 characters; symbols at most 100 characters.

Every action is in each card's right-click menu. Set `cardButton: true` and
an SF Symbol name in `symbol` (for example `bubble.left`) to also show the
action as a button on the card, before the preview and favourite buttons,
while the pointer is on the card. The label is the button's tooltip and
accessibility label; the button shows the symbol only. A card shows at most
2 such buttons: the first marked actions in your list that apply to its
kind. An action with no `symbol`, or with a name that the user's macOS does
not have, gets no button (it stays in the menu, and the next marked action
takes its place). A click sends the same `action` event as the menu, and
the notch closes. What happens next is up to your app; Tote opens nothing.

The action with the id `quick-note` also runs from the notch's quick note
button. Without it, that button is hidden.

A clip reaches your app only when the user picks an action on it. Tote
never sends clips on its own.

## Permissions

Tote works with no permission. More permissions unlock more features. macOS
will most likely name your app in its prompts, because your app starts the
helper.

| Permission | Used for | Asked | Without it |
|---|---|---|---|
| None | History, search, OCR, notch, copy back | | |
| Accessibility | Paste into the app in front | On the first paste | Enter copies; the user presses Cmd+V |
| Screen Recording | Text capture (select an area and read its text) | On the first use of text capture | The tool asks first |

The first time the notch opens, it shows a one-time notice: Tote is saving
clipboard history, and more permissions unlock more features. The notice
names your app as the place to turn Tote off, so give the user that switch
(`paused`) in your settings.

## Default categories

Each default is `{ id, name, color }`. `color` is one of `red`, `orange`,
`yellow`, `green`, `teal`, `blue`, `purple`, `pink`. Limits: at most 12
defaults; ids unique, not empty and at most 100 characters; names with
text, at most 32 characters, and different from each other (case aside).
`startTote` throws `badOptions` for a list outside these limits.

- Tote adds a default the first time it sees its id, after the user's own
  categories, and records the id in its history. Keep each id the same in
  every release.
- From then on the category is the user's. A rename, recolour or delete is
  never undone, and a later change to the default's name or colour in your
  app changes nothing.
- A default whose name the user already has (case aside) is recorded and
  not added a second time.
- A default you stop sending stays, with its clips.
- Clips go in a category only when the user puts them there.

Clear history keeps the record. If the database file is damaged, the new
history has no record, and your defaults are added again.

## What Tote never stores or sends

- Copies marked `org.nspasteboard.ConcealedType`,
  `org.nspasteboard.TransientType` or `org.nspasteboard.AutoGeneratedType`
  (for example from password managers) are never stored, logged or sent to
  your app. Mark your app's own temporary pasteboard writes with
  `TransientType` to keep them out of the history.
- Copies that look like secrets (card numbers, API keys, private keys,
  `.env` content) are not stored, unless your app sets `skipSecrets: false`.
  That setting never reaches the marked types above.
- Clipboard content never goes to logs, error messages or the network. The
  helper logs ids, types and steps to stderr, which the client passes to
  your app's stderr.

## The data folder

Everything Tote keeps is in `dataDir`:

| Path | What |
|---|---|
| `tote.sqlite` (and `-wal`, `-shm`) | The history: clips, categories, and the settings Tote keeps for itself |
| `blobs/` | Large clip data (images, big copies), one file per content |
| `exports/` | Images sent to your app by an action, kept about a day |
| `damaged/` | The last database file that was damaged, if one ever was |

Do not write into this folder.

**Clear history.** Give your settings screen a Clear history button that
calls `await tote.clearHistory()`. It deletes every clip that is not pinned
or favourite (with its blobs), empties `exports/` and removes `damaged/`,
and resolves with the number of clips deleted. Pinned and favourite clips
and the categories stay. To delete everything, those included, stop Tote
and delete the folder.

## Crashes and restarts

- **The helper exits or crashes.** The client restarts it with a back-off
  (0.5 s at first, then up to 30 s between tries; back to 0.5 s after a run
  of 30 s or more) and sends your actions and settings again. Requests in
  flight are rejected with `helperExited`. Nothing is lost: the history is
  in SQLite, and images that wait for OCR are read after the restart.
- **The helper does not start** (a wrong path, no execute permission): you
  get `helperFailedToStart`, and the client tries again with the same
  back-off.
- **The helper and the client do not match** (`protocolMismatch`): the
  client stops the helper and does not restart it. Ship the helper and the
  client from the same release.
- **The database file is damaged.** At launch, the helper moves the damaged
  file to `<dataDir>/damaged/` and starts an empty history, and your app
  gets one `error` event with the code `internal`. Only the last damaged
  copy is kept. Other problems (a full disk, a folder Tote cannot write)
  are not treated as damage: the helper keeps the file and runs without a
  history until the problem is fixed.

## The stdio protocol

You do not need this if you use the npm client. It is for an app in another
language.

- Start: `ToteHelper.app/Contents/MacOS/ToteHelper --data-dir <absolute path>`.
- Messages are UTF-8 JSON, one per line. Your app writes to the helper's
  stdin; the helper writes to its stdout. stderr is the helper's log.
- `protocol/tote.schema.json` defines every message. The Swift and
  TypeScript types are generated from it.
- The helper's first line is `hello`, with `protocolVersion`. Stop a helper
  whose version is not yours.
- Requests carry an `id`; the answer carries it back as `replyTo`.

| Your app sends | The helper answers |
|---|---|
| `settings.get` | `settings` |
| `settings.set` (the complete settings) | `settings` (now in force), or `event.error` with `badSettings` |
| `actions.set` | `actions`, or `event.error` with `badMessage` |
| `defaultCategories.set` | `defaultCategories` (the ids added), or `event.error` with `badMessage` or `internal` |
| `pasteboard.requestAccess` | `pasteboard.access` |

The helper also sends these on its own: `status` (after `hello`, and each
time it changes), `event.action` and `event.error`.

- Large data never crosses stdio: images and files go by path.
- Close stdin to stop the helper. SIGTERM also stops it cleanly.
- A line that is not a valid message gets `event.error` with `badMessage`.
  The helper never echoes the line.

## Develop

```
scripts/check.sh            the one gate: lint, build, tests, npm, protocol
npm --prefix example start  a small Electron app that embeds Tote
scripts/release.sh          the release files in build/release/ (publishes nothing)
```

`DESIGN.md` holds the product decisions. `AGENTS.md` holds the rules for
the code and the commands.

## Licence

MIT. Copyright (c) 2026 The Sully team. See `LICENSE`.
