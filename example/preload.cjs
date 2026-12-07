// Gives the page five calls and nothing else (context isolation stays on).
const { contextBridge, ipcRenderer } = require("electron");

contextBridge.exposeInMainWorld("tote", {
  onEvent: (listener) => ipcRenderer.on("tote", (_event, entry) => listener(entry)),
  getSettings: () => ipcRenderer.invoke("tote:get-settings"),
  togglePause: () => ipcRenderer.invoke("tote:toggle-pause"),
  toggleScreenshots: () => ipcRenderer.invoke("tote:toggle-screenshots"),
  toggleTheme: () => ipcRenderer.invoke("tote:toggle-theme"),
});
