// Plain page: latest status, settings, and a list of events. No styling work.
const status = document.getElementById("status");
const settings = document.getElementById("settings");
const events = document.getElementById("events");

function showError(error) {
  settings.textContent = `error: ${error.message}`;
}

window.tote.onEvent((entry) => {
  if (entry.kind === "status") status.textContent = JSON.stringify(entry.value, null, 2);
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
