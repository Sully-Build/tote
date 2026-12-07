# Tote: research

The evidence behind `DESIGN.md`. Gathered 2026-12-06 by research agents from
public pages. Items marked *unverified* had no source we could confirm.

## 1. Supaste, the inspiration

Mac app, https://www.supaste.com/. Local-first clipboard and screenshot
history. $15 to $29 one-time, one device. Free iOS companion. Requires
macOS 14+. #4 of the day on Product Hunt (June 2026), Awwwards Honorable
Mention. Users praise the visual, card-based look, "clean, native-feeling"
UI, the Dynamic Island style, local-first, and the one-time price.

### Features (from the site, changelog and App Store)
- Captures text, links, images, files, code, colours, screenshots; groups by
  type, source app and custom categories.
- Ctrl+Cmd+V opens Quick Paste from any app. Ctrl+Cmd+0–9 pastes one of the
  last 10 clips with no window. All shortcuts can be changed or removed.
- Notch shelf: clips sit in the notch; drag out into any app; arrows move
  between cards, Space previews, Enter pastes (v1.5). Click can paste, copy,
  or follow a set workflow. Clip size can be changed (v1.6). Large-image
  speed and memory fixes (v1.9).
- OCR on screenshots and images.
- Multi-clip copy: items from different apps join into one card.
- Inline shortcuts: `;welcome` expands to a saved clip.
- Reminders on clips: a time, a date, or when you return to the source app.
- Rules (v1.9): skip items over 1 to 250 MB; skip types (images, videos,
  audio, assets, design copies, files); optional "skipped" toast.
- Search tokens `@Finder`, `@image`, `@text`, `@link`, `@email`.
- Paste as uppercase, lowercase, capitalised, or plain text (v1.5).
- Tools: colour picker, text capture, quick notes.
- Apple Intelligence rewrite and summarise; Dropbox sharing; iCloud sync
  (v1.7).
- iOS: keyboard with smart suggestions, multi-insert, works without Full
  Access; Home Screen widget; share sheet save.

### Privacy (from /privacy and /terms)
- History stored on the Mac (`~/Library/Application Support/Supaste/`). No
  analytics or telemetry.
- Detects and avoids saving passwords, API keys, private keys, SSH keys,
  tokens, card numbers, `.env` files. "Automated detection is not perfect."
- Retention choice: 7, 15, 30, 90 days or forever; favourites and pins kept.
- The privacy policy says "We do not provide cloud sync", but the homepage
  sells iCloud sync. **We must not repeat this contradiction.**

### Notch behaviour
- From the user's screenshot: large pure black panel (about half the screen
  wide, about 300 pt high) that blends into the menu bar; search, tool
  buttons, category chips, a "Today" row of large cards with `^⌘N` badges;
  a separate preview panel below. Details in `DESIGN.md` section 3.
- *Unverified*: exact open trigger (hover or click), hover delay, spring
  values, and behaviour on Macs without a notch. The maker said on Product
  Hunt that moving the panel to other screen edges was planned.

## 2. Competitors

| App | Model | Standout |
|---|---|---|
| Paste | ~$30/yr | Visual timeline, pinboards, iCloud + iOS, OCR search |
| Maccy | Free, MIT | Minimal, keyboard-first, skips concealed/transient types |
| Raycast | Free / Pro | OCR, paste sequentially, ignored apps, save as snippet |
| Alfred | Paid once | History + snippets + workflows |
| PastePal | $14.99 | iCloud, iOS keyboard, area OCR, Cmd+1–9 |
| CopyQ | Free, GPL-3 | Cross-platform, scripting, tabs |
| Ditto | Free, GPL-3 | Windows, database, network sync |
| Clipy | Free, MIT | Snippet folders |

Things Supaste combines that others mostly do not: the notch shelf,
Ctrl+Cmd+0–9 with no UI, clip-attached triggers, reminders on clips.

## 3. Open-source code

| Repo | Licence | Use |
|---|---|---|
| [p0deje/Maccy](https://github.com/p0deje/Maccy) | MIT | Capture behaviour, skipped types list, paste |
| [MrKai77/DynamicNotchKit](https://github.com/MrKai77/DynamicNotchKit) | MIT | `NotchShape`, non-activating panel, no-notch fallback |
| [Lakr233/NotchDrop](https://github.com/Lakr233/NotchDrop) | MIT | Notch size formula, hover monitors, drag in/out |
| [EcoPasteHub/EcoPaste](https://github.com/EcoPasteHub/EcoPaste) | Apache-2.0 | Feature ideas (Tauri + React) |
| [TheBoredTeam/boring.notch](https://github.com/TheBoredTeam/boring.notch) | **GPL-3, read only** | Hover delay and spring values (numbers only) |
| [hluk/CopyQ](https://github.com/hluk/CopyQ) | **GPL-3, read only** | Ideas |
| [espanso/espanso](https://github.com/espanso/espanso) | **GPL-3, read only** | Text expansion ideas (later version) |
| [PasteBar](https://github.com/PasteBar/PasteBarApp) | Non-standard, check first | Ideas only until checked |

## 4. Notch facts

### Reference app values (from their source code)
| | Open trigger | Animation | Open size |
|---|---|---|---|
| Boring Notch | Hover 0.3 s | Open spring(0.42, 0.8); close spring(0.45, 1.0); interactive spring(0.38, 0.8) | 640 x 190 |
| NotchDrop | Hover pops +4 px with haptic; click opens; file drag within 32 px opens | interactiveSpring(0.5, bounce 0.25) | 600 x 160 |
| DynamicNotchKit | Host decides | Open .bouncy(0.4) with notch, .snappy(0.4) without; close .smooth(0.4) | Fits content |

### How to build it
- Notch size: width = `screen.frame.width - auxiliaryTopLeftArea.width -
  auxiliaryTopRightArea.width`; height = `safeAreaInsets.top`. Built-in
  screen via `CGDisplayIsBuiltin`.
- Window: `NSPanel`, `[.borderless, .nonactivatingPanel]`, level above the
  menu bar (`.screenSaver` or `.statusBar + 8`), `canJoinAllSpaces`,
  `stationary`, `fullScreenAuxiliary`, `canBecomeKey = true`. NotchDrop
  activates its app on open; we must not (paste-on-Enter needs the target
  app to stay in front).
- Click-through: fully transparent pixels pass clicks to the app below.
- Drag-out: SwiftUI `.draggable` or an `NSDraggingSource` view, offering every
  original type.

### Why native Swift and not Electron
An Electron `type: 'panel'` window can sit over the notch and avoid focus
stealing, but: showing over fullscreen apps calls `app.dock.hide()` unless
worked around (hides the host's Dock icon), `webContents.startDrag` takes
file paths only (no rich drag-out), and springs run behind the Chromium
compositor. All four reference apps are SwiftUI.

## 5. Technical building blocks

- Clipboard watch: no change event on macOS. Poll
  `NSPasteboard.general.changeCount` (Maccy: 500 ms default; we use 250 ms).
- Skip types (spec: http://nspasteboard.org/): `org.nspasteboard.ConcealedType`,
  `TransientType`, `AutoGeneratedType`; `org.nspasteboard.source` gives the
  source bundle id.
- Paste into another app: write, mark own, `CGEventPost` Cmd+V. Needs
  Accessibility (`AXIsProcessTrusted`).
- Hotkeys: Carbon `RegisterEventHotKey`, no permission needed.
- OCR: Vision `VNRecognizeTextRequest`, on device.
- Screenshot folder: `defaults read com.apple.screencapture location`; detect
  by `kMDItemIsScreenCapture`; macOS writes a temp file then renames it.
- Storage: SQLite with FTS5 `trigram` tokenizer (search inside words and in
  languages without spaces). GRDB.swift (MIT) supports FTS5.
- Text expansion (later): needs Input Monitoring (`CGEventTap`); Secure
  Input blocks it in password fields.

## 6. Clipboard privacy on new macOS

Researched 2026-12-06.

**Result: nothing is enforced today.** No shipping macOS (through 27.2)
shows an alert or needs a permission for background pasteboard reads.
- Apple's AppKit updates (April 2025) still call it "an upcoming feature".
  macOS 27.2 release notes only remove the `EnablePasteboardPrivacyDeveloperPreview`
  default; they do not turn the alert on. Blog posts that say 27.2 made it
  permanent are wrong.
- A probe on macOS 27.2 (26B123): a fresh, ad-hoc-signed `LSUIElement` app
  read `accessBehavior == .alwaysAllow` and read the clipboard with no alert.
  When enforced, a fresh app reports `.default`.
- Matches reports from Felix Schwarz and Léo Natan (via
  https://mjtsai.com/blog/2025/05/12/pasteboard-privacy-preview-in-macos-15-4/)
  and the kopi spike
  (https://github.com/code-devanshu/kopi/blob/main/docs/spikes/0001-macos-pasteboard-access.md).

**Check each new macOS** (beta or release) with `scripts/pasteboard-probe.sh`.
It builds a fresh app (a new bundle id each run), launches it through
LaunchServices and prints the `accessBehavior` it reads. It reads no
clipboard types or content, so it never shows the alert, but it does talk to
the real general pasteboard: run it by hand, not in CI. Exit 0 =
`alwaysAllow`, not enforced; exit 2 = `default`, enforcement has arrived
(Tote's S17 handling goes live; the script prints the next steps).
`--build-only` builds without launching.

**When Apple turns it on** (`NSPasteboard.AccessBehavior`, macOS 15.4+):
- States: `.default` (never prompted), `.ask`, `.alwaysAllow`, `.alwaysDeny`.
  Read-only; no API to request access.
- The alert's "Allow" lasts one copy only, so a clipboard manager needs the
  user to pick **Always Allow** in System Settings > Privacy & Security >
  Paste from Other Apps. Apple says apps should guide users there with an
  onboarding flow, not from the alert.
- Deep link (community-reported, unverified):
  `x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Pasteboard`
- Reading `changeCount`, `types` and item counts does not prompt (measured by
  third-party spikes, not documented). `detectedPatterns` / `detectedMetadata`
  do not prompt; `detectedValues` does.
- Pitfalls seen with the preview on: pasteboard calls off the main thread
  crashed; an unanswered read blocks about 60 s then returns `nil`; a
  headless process hangs instead of prompting.
- No entitlement or Info.plist key exists for it.

**Unverified:** whether the grant goes to the helper or to the parent app.
General TCC behaviour suggests a helper spawned as a child process is
attributed to the parent (Sully); one launched through LaunchServices
(`open` / `NSWorkspace`) gets its own grant.

**Other apps:** official Maccy has done nothing yet; the pgilad/Maccy fork
warns in its panel and opens the Settings pane; Raycast and Paste: nothing
found; Clipsody and kopi gate reads on `accessBehavior`.

**Checklist once the probe says enforced** (Tote's handling, BUILD_PLAN S17,
goes live; run each item on that Mac with Tote inside the host app):
- [ ] Record the macOS version and build in this section.
- [ ] Copy text while Tote is not listed in Paste from Other Apps: no
  alert, no clip; status `pasteboardAccess.state` is `needsAccess` and
  `copiesNotSaved` goes up by one per copy.
- [ ] Click the host's access button (`requestPasteboardAccess()`): one
  macOS alert; the answer is `asked`; the app is now listed in Paste from
  Other Apps. Note which app is listed (Tote or the host, decision 26).
- [ ] Pick Always Allow: status turns `allowed` within 2 s; the next copy
  is a clip; the copies made before are not.
- [ ] Pick Always Deny: status `denied`; copies are counted, none read, no
  alert.
- [ ] With a password (a concealed type) on the clipboard, click the
  button: the answer is `nothingToRead`, no alert, nothing read.

## 7. Checks run 2026-12-06

- **Search storage** (macOS 27.2, built-in SQLite 3.54.0): FTS5 with
  `tokenize='trigram'` works. Matched: "properti" inside "properties",
  "café" / "CAFÉ" (case-insensitive), "sumé" inside "Résumé", "東京都" in
  Japanese text. Did not match 2-character terms ("東京", "fé"): trigram
  needs 3+ characters, so short terms need a fallback.
- **Names:** GitHub org `Sully-Build` exists; `Sully-Build/tote` is free.
  `@sully-build/tote` is not on npm; no packages found under the scope. The
  npm org must be created before publishing. Unscoped `tote` is taken.
- **Permission attribution** (macOS 27.2): a tiny program that only calls
  `AXIsProcessTrusted()` (no prompt), started as a child of Sully, returned
  `true` with no grant of its own. macOS attributes a child process's
  permissions to the responsible app (Sully). So with decision 26, Tote's
  helper inside Sully uses Sully's Accessibility grant, and any Screen
  Recording or future clipboard prompt will name Sully. The second run
  (the same program as its own app, launched by macOS) failed to launch
  (error -10825) and was not retried; it is not needed for decision 26.
