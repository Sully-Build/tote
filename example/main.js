// Dev and test app that embeds Tote. Never published. S7 starts the helper
// through @sully-build/tote here and shows its status and events.
import { app, BrowserWindow } from 'electron';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const here = path.dirname(fileURLToPath(import.meta.url));

app.whenReady().then(() => {
  const window = new BrowserWindow({ width: 640, height: 420, title: 'Tote example' });
  window.loadFile(path.join(here, 'index.html'));
});

app.on('window-all-closed', () => app.quit());
