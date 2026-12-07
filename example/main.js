// Dev and test app that embeds Tote. Never published. It starts the helper
// through @sully-build/tote, the way a host does (DESIGN.md section 5), and
// shows its status and events in a plain window.
//
//   npm --prefix example install
//   npm --prefix example start
//
// `prestart` builds the npm package (npm/dist) and ToteHelper.app (build/).
// Set TOTE_HELPER_PATH to use another helper build.
import { app, BrowserWindow, ipcMain } from "electron";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { startTote } from "@sully-build/tote";

const here = path.dirname(fileURLToPath(import.meta.url));
const helperPath =
  process.env.TOTE_HELPER_PATH ?? path.resolve(here, "..", "build", "ToteHelper.app");

/** @type {import("@sully-build/tote").Tote | undefined} */
let tote;
/** @type {BrowserWindow | undefined} */
let window;

function show(kind, value) {
  window?.webContents.send("tote", { kind, value, at: new Date().toISOString() });
}

app.whenReady().then(() => {
  window = new BrowserWindow({
    width: 720,
    height: 520,
    title: "Tote example",
    webPreferences: { preload: path.join(here, "preload.cjs") },
  });
  window.loadFile(path.join(here, "index.html"));

  tote = startTote({
    helperPath,
    dataDir: path.join(app.getPath("userData"), "tote"),
    // "quick-note" also drives the notch's quick note button (S16).
    // R1: the first two are also buttons on each card they apply to (hover a
    // card). "attach-image" is for images only, so a text card shows just
    // the chat button. Every action stays in the right-click menu.
    actions: [
      {
        id: "send-to-chat",
        label: "Send to chat",
        types: ["any"],
        symbol: "bubble.left",
        cardButton: true,
      },
      {
        id: "attach-image",
        label: "Attach image",
        types: ["image"],
        symbol: "paperclip",
        cardButton: true,
      },
      { id: "log", label: "Log in example", types: ["any"] },
      { id: "quick-note", label: "Quick note", types: ["text", "image"] },
    ],
    // R5: added the first time Tote sees each id, then the user's to rename,
    // recolour or delete. Keep the ids the same in every release.
    defaultCategories: [
      { id: "example-prompts", name: "Prompts", color: "purple" },
      { id: "example-reading-list", name: "Reading list", color: "green" },
    ],
  });
  // The helper captures nothing until the host's first settings arrive (a
  // real host passes its saved settings to startTote). This example has none
  // saved, so it sends the helper's defaults back to start capture.
  tote
    .getSettings()
    .then((settings) => tote?.setSettings(settings))
    .catch((error) => show("error", error));
  tote.on("status", (status) => show("status", status));
  tote.on("error", (error) => show("error", error));
  // Shows the clip's id and kind only: clip text stays out of logs (AGENTS.md rule 7).
  // Paths are shown (files and exported images), never text.
  tote.on("action", ({ id, clip }) =>
    show("action", { id, clipId: clip.id, kind: clip.kind, paths: clip.paths }),
  );
  window.webContents.on("did-finish-load", () => show("status", tote?.status()));
});

ipcMain.handle("tote:get-settings", () => tote?.getSettings());
// Screenshot history is on by default (R11): the helper reads the screenshot
// folder at the first settings, so macOS asks for Desktop access at start.
// The switch turns it off and on; turning it on again also makes the helper
// read the folder again, so a grant made in System Settings shows.
ipcMain.handle("tote:toggle-screenshots", async () => {
  if (tote === undefined) return undefined;
  const settings = await tote.getSettings();
  return tote.setSettings({ ...settings, screenshotHistory: !settings.screenshotHistory });
});
// Absent means on (item R12), so the first click turns the checks off.
ipcMain.handle("tote:toggle-secrets", async () => {
  if (tote === undefined) return undefined;
  const settings = await tote.getSettings();
  return tote.setSettings({ ...settings, skipSecrets: settings.skipSecrets === false });
});
ipcMain.handle("tote:toggle-pause", async () => {
  if (tote === undefined) return undefined;
  const settings = await tote.getSettings();
  return tote.setSettings({ ...settings, paused: !settings.paused });
});

let quitting = false;
app.on("before-quit", (event) => {
  if (quitting || tote === undefined) return;
  // Let the helper exit before the app does.
  event.preventDefault();
  quitting = true;
  tote.stop().finally(() => app.quit());
});

app.on("window-all-closed", () => app.quit());

// S16: switches between a sample host theme and Tote's own look, so the
// notch can be checked by eye with both.
ipcMain.handle("tote:toggle-theme", async () => {
  if (tote === undefined) return undefined;
  const settings = await tote.getSettings();
  const { theme, ...rest } = settings;
  return tote.setSettings(
    theme === undefined
      ? { ...rest, theme: { accent: "#2a9d8f", fontFamily: "Georgia", cornerRadius: 6 } }
      : rest,
  );
});
