# Changelog

Each release has two parts with the same version: the npm package
`@sully-build/tote` and `ToteHelper-<version>.zip` (with its `.sha256`) on
the GitHub Release `v<version>`. Ship both from the same release.

## 0.1.0

The first release.

### What Tote does

Tote is a clipboard and screenshot history for macOS that opens from the
MacBook notch. You embed it in your own app; it is not an app on its own.

- Keeps a history of text, links, images, files, code, colours and
  screenshots, with the app each one came from. Screenshot history is on
  by default: each screenshot macOS saves is added.
- Opens from the notch (or a small pill on a screen with no notch), and from
  any app with Cmd+Shift+V. Enter pastes into the app in front;
  Ctrl+Cmd+1 to 0 paste the last 10 clips with no UI.
- Drag files, images or text near the notch: it opens as a drop target, and
  the drop is saved like a copy.
- Search over text and the text in images (OCR with macOS Vision), with
  filters by kind and app.
- Cards show a picture of files (Quick Look), and up to 2 auto-tag labels
  (error, stack trace, terminal output); a click on a label filters by it.
- Each card has a menu (right-click, or the three-dot button): your app's
  actions, pin, favourite, Paste As (plain text, upper, lower or
  capitalised case), categories and delete. Like macOS menus, it also works
  with press, drag and release.
- Delete one clip from the menu or with Cmd+Delete (Delete when the search
  field is empty). A "Deleted, Undo" bar shows for about 5 s, and Cmd+Z
  brings the clip back.
- Categories, pinned and favourite clips, an expanded grid view, a preview
  panel and drag-out into other apps.
- Tools in the notch: colour picker, text capture (select an area and read
  its text) and quick note (sent to your app). A colour or text result is
  also copied; a short message shows when a tool finds nothing or fails.
- Auto-tags: error, stack trace, terminal output, JSON, URL, colour, code.
- Your app adds its own actions on clips (and up to 2 buttons on each
  card), the user's default categories, and its accent colour, font and
  card radius.
- Never stores copies that apps mark concealed, transient or
  auto-generated (password managers), and by default skips copies that look
  like secrets. Clipboard content never goes to logs or the network.

### Permissions your users will see

macOS will most likely name your app in these prompts, because your app
starts the helper.

- **The screenshot folder** (often the Desktop): asked at the
  first start, because screenshot history is on by default.
  `status().helper.screenshotAccess` tells your app the answer; set
  `screenshotHistory: false` to never ask.
- **Accessibility**: asked on the first paste. Without it, Enter only
  copies and the user presses Cmd+V.
- **Screen Recording**: asked on the first use of text capture.

History, search, OCR, the notch and copy back need no permission.

### Requirements

- Apple silicon Macs (M1 or later), macOS 14 (Sonoma) or later. The helper
  is built for arm64 only; it does not run on Intel Macs.
- Node 22.18 or later for the client.
- Protocol version 1.

### Install in a host app

1. Add the client at the same version: `npm install @sully-build/tote@0.1.0`.
2. Download `ToteHelper-0.1.0.zip` and `ToteHelper-0.1.0.zip.sha256` from
   the GitHub Release `v0.1.0`.
3. Verify the checksum, next to the two files. Stop if it does not print
   `OK`:

   ```
   shasum -a 256 -c ToteHelper-0.1.0.zip.sha256
   ```

4. Unzip with `ditto -x -k ToteHelper-0.1.0.zip .` (it keeps the bundle
   intact).
5. Sign `ToteHelper.app` with your own Developer ID certificate, ship it in
   your app's resources and notarize your app as usual. The zip is only
   ad hoc signed:

   ```
   codesign --force --options runtime --timestamp \
     --sign "Developer ID Application: Your Name (TEAMID)" ToteHelper.app
   ```

6. Start it from your main process with `startTote` (see the README).

Keep the bundle id `com.sully-build.tote.helper` unchanged: macOS ties the
permissions a user grants to it.
