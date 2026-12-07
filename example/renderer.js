// Plain page: latest status, settings, and a list of events. No styling work.
const status = document.getElementById("status");
const settings = document.getElementById("settings");
const events = document.getElementById("events");
const screenshotAccess = document.getElementById("screenshot-access");

function showError(error) {
  settings.textContent = `error: ${error.message}`;
}

// R11: what a host shows in its settings. Denied means the user said no to
// the macOS prompt for the screenshot folder (often the Desktop).
function describeScreenshotAccess(access) {
  if (access === undefined) return "not reported (no screenshot history in this helper)";
  if (access.state === "denied") {
    return `denied: screenshot history needs access to ${access.folder}. Allow it in System Settings > Privacy & Security > Files and Folders, then turn screenshot history off and on.`;
  }
  return access.folder === undefined ? access.state : `${access.state} (${access.folder})`;
}

window.tote.onEvent((entry) => {
  if (entry.kind === "status") {
    status.textContent = JSON.stringify(entry.value, null, 2);
    screenshotAccess.textContent = describeScreenshotAccess(entry.value?.helper?.screenshotAccess);
  }
  const item = document.createElement("li");
  item.textContent = `${entry.at} ${entry.kind} ${JSON.stringify(entry.value)}`;
  events.prepend(item);
});

document.getElementById("get-settings").addEventListener("click", () => {
  window.tote
    .getSettings()
    .then((value) => (settings.textContent = JSON.stringify(value, null, 2)))
    .catch(showError);
});

document.getElementById("toggle-pause").addEventListener("click", () => {
  window.tote
    .togglePause()
    .then((value) => (settings.textContent = JSON.stringify(value, null, 2)))
    .catch(showError);
});

document.getElementById("toggle-theme").addEventListener("click", () => {
  window.tote
    .toggleTheme()
    .then((value) => (settings.textContent = JSON.stringify(value, null, 2)))
    .catch(showError);
});

document.getElementById("toggle-screenshots").addEventListener("click", () => {
  window.tote
    .toggleScreenshots()
    .then((value) => (settings.textContent = JSON.stringify(value, null, 2)))
    .catch(showError);
});

document.getElementById("toggle-secrets").addEventListener("click", () => {
  window.tote
    .toggleSecrets()
    .then((value) => (settings.textContent = JSON.stringify(value, null, 2)))
    .catch(showError);
});
