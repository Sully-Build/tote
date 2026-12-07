import assert from "node:assert/strict";
import {
  mkdirSync,
  mkdtempSync,
  readFileSync,
  rmSync,
  symlinkSync,
  writeFileSync,
} from "node:fs";
import { tmpdir } from "node:os";
import path from "node:path";
import { after, test } from "node:test";
import { fileURLToPath } from "node:url";

import { ToteError, startToteWith, type Timing } from "../src/client.ts";
import type { Tote, ToteEvents, ToteStatus } from "../src/index.ts";
import type { HostAction, Settings } from "../src/protocol.generated.ts";
import type { FakeLogEntry, FakeScenario } from "./fake-helper/fake-helper.ts";

// The client against the fake helper (BUILD_PLAN.md S7): a real child
// process speaking the real protocol, with no clipboard, screen or
// permission behind it. Timings are shortened so the suite stays fast.
//
// Wall-clock limits that only stop a hang (waiting for an event, the hello
// and request limits of tests that do not test them) are long, because a
// green run returns as soon as the event comes: under load (ENV-4, load
// average over 100) starting a node process can take seconds. Tests of a
// time behaviour set their own short limit and compare times with a wide
// gap.

const fakeHelper = fileURLToPath(
  new URL("./fake-helper/fake-helper.ts", import.meta.url),
);
const root = mkdtempSync(path.join(tmpdir(), "tote-client-test-"));

const fast: Timing = {
  backoffMs: [50, 150, 400],
  stableMs: 5000,
  helloTimeoutMs: 10000,
  requestTimeoutMs: 10000,
  pasteboardRequestTimeoutMs: 10000,
  stopGraceMs: 400,
};

const custom: Settings = {
  paused: true,
  retention: "days7",
  maxItemSizeMB: 20,
  ignoredApps: ["com.example.vault"],
  skippedTypes: [],
  clickAction: "copy",
  screens: [{ screenId: "UUID-1", mode: "pill" }],
};

let dirCount = 0;
function dataDirWith(scenario: FakeScenario = {}): string {
  const dir = path.join(root, `run-${++dirCount}`);
  mkdirSync(dir);
  writeFileSync(path.join(dir, "fake-helper.json"), JSON.stringify(scenario));
  return dir;
}

function readLog(dataDir: string): FakeLogEntry[] {
  try {
    return readFileSync(path.join(dataDir, "fake-helper.log"), "utf8")
      .trim()
      .split("\n")
      .filter((line) => line !== "")
      .map((line) => JSON.parse(line) as FakeLogEntry);
  } catch {
    return [];
  }
}

const started: Tote[] = [];
after(async () => {
  // Stop every helper before removing the folders they write to.
  await Promise.all(started.map((tote) => tote.stop()));
  rmSync(root, { recursive: true, force: true });
});

function start(
  dataDir: string,
  extra: {
    settings?: Settings;
    actions?: HostAction[];
    helperPath?: string;
    timing?: Partial<Timing>;
  } = {},
): Tote {
  const tote = startToteWith(
    {
      helperPath: extra.helperPath ?? fakeHelper,
      dataDir,
      ...(extra.settings ? { settings: extra.settings } : {}),
      ...(extra.actions ? { actions: extra.actions } : {}),
    },
    { ...fast, ...extra.timing },
  );
  started.push(tote);
  return tote;
}

/** Resolves with the first event that matches, or fails after `ms`. */
function next<E extends keyof ToteEvents>(
  tote: Tote,
  event: E,
  match: (value: ToteEvents[E]) => boolean = () => true,
  ms = 20000,
): Promise<ToteEvents[E]> {
  return new Promise((resolve, reject) => {
    const timer = setTimeout(() => {
      off();
      reject(new Error(`no matching ${event} event within ${ms} ms`));
    }, ms);
    const off = tote.on(event, (value) => {
      if (!match(value)) return;
      clearTimeout(timer);
      off();
      resolve(value);
    });
  });
}

const running = (tote: Tote): Promise<ToteStatus> =>
  tote.status().state === "running"
    ? Promise.resolve(tote.status())
    : next(tote, "status", (status) => status.state === "running");

async function until(check: () => boolean, ms = 20000): Promise<void> {
  const end = Date.now() + ms;
  while (!check()) {
    if (Date.now() > end) throw new Error("condition not met in time");
    await new Promise((resolve) => setTimeout(resolve, 20));
  }
}

function isAlive(pid: number): boolean {
  try {
    process.kill(pid, 0);
    return true;
  } catch {
    return false;
  }
}

test("starts the helper with --data-dir and reports its status", async () => {
  const dataDir = dataDirWith();
  const tote = start(dataDir);
  assert.deepEqual(tote.status(), { state: "starting", helper: null });
  const status = await next(tote, "status", (value) => value.helper !== null);
  assert.deepEqual(status, {
    state: "running",
    helper: {
      clipCount: 0,
      permissions: {
        accessibility: "notGranted",
        screenRecording: "notGranted",
      },
    },
  });
  assert.deepEqual(readLog(dataDir)[0]?.args, ["--data-dir", dataDir]);
});

test("sends the start settings after hello, and getSettings reads them back", async () => {
  const dataDir = dataDirWith();
  const tote = start(dataDir, { settings: custom });
  assert.deepEqual(await tote.getSettings(), custom);
  const received = readLog(dataDir).filter(
    (entry) => entry.event === "received",
  );
  assert.deepEqual(
    received.map((entry) => entry.type),
    ["settings.set", "settings.get"],
  );
});

test("setSettings answers with the settings in force", async () => {
  const tote = start(dataDirWith());
  assert.deepEqual(await tote.setSettings(custom), custom);
  assert.deepEqual(await tote.getSettings(), custom);
});

test("setSettings refuses settings that do not match the schema, without sending them", async () => {
  const dataDir = dataDirWith();
  const tote = start(dataDir);
  await running(tote);
  const bad = { ...custom, retention: "SECRET-CLIP" } as unknown as Settings;
  await assert.rejects(tote.setSettings(bad), (error: unknown) => {
    assert.ok(error instanceof ToteError);
    assert.equal(error.code, "badSettings");
    assert.equal(error.message.includes("SECRET"), false);
    return true;
  });
  assert.equal(
    readLog(dataDir).some((entry) => entry.type === "settings.set"),
    false,
  );
});

// Item R12: the host's switch for Tote's own secret checks. Absent means
// on; the client passes the value through and never decides for the helper.
test("skipSecrets reaches the helper as given, and a non-boolean is refused before it is sent", async () => {
  const dataDir = dataDirWith();
  const tote = start(dataDir);
  await running(tote);
  const off: Settings = { ...custom, skipSecrets: false };
  assert.deepEqual(await tote.setSettings(off), off);
  const sent = readLog(dataDir).filter(
    (entry) => entry.type === "settings.set",
  );
  assert.equal(sent.length, 1);
  assert.equal(sent[0]?.settings?.skipSecrets, false);

  const bad = { ...custom, skipSecrets: "no" } as unknown as Settings;
  await assert.rejects(tote.setSettings(bad), (error: unknown) => {
    assert.ok(error instanceof ToteError);
    assert.equal(error.code, "badSettings");
    assert.match(error.message, /skipSecrets/);
    return true;
  });
  assert.equal(
    readLog(dataDir).filter((entry) => entry.type === "settings.set").length,
    1,
  );
});

test("a settings.set the helper refuses rejects with its code", async () => {
  const tote = start(dataDirWith({ refuseSettings: true }));
  await assert.rejects(tote.setSettings(custom), {
    name: "ToteError",
    code: "badSettings",
    message: "fake: refused",
  });
});

test("relays action events as { id, clip } until the listener is removed", async () => {
  const clip = { id: "c1", kind: "text", text: "hi", paths: [] };
  const line = JSON.stringify({
    type: "event.action",
    actionId: "send-to-chat",
    clip,
  });
  const tote = start(dataDirWith({ afterHello: [line], afterSet: [line] }));
  const seen: ToteEvents["action"][] = [];
  const off = tote.on("action", (event) => seen.push(event));
  await until(() => seen.length === 1);
  assert.deepEqual(seen, [{ id: "send-to-chat", clip }]);
  off();
  await tote.setSettings(custom); // the fake sends the action again
  await new Promise((resolve) => setTimeout(resolve, 100));
  assert.equal(seen.length, 1);
});

test("relays helper status changes", async () => {
  const later = JSON.stringify({
    type: "status",
    status: {
      clipCount: 7,
      permissions: { accessibility: "granted", screenRecording: "notGranted" },
    },
  });
  const tote = start(dataDirWith({ afterHello: [later] }));
  const status = await next(
    tote,
    "status",
    (value) => value.helper?.clipCount === 7,
  );
  assert.equal(status.state, "running");
  assert.equal(tote.status().helper?.permissions.accessibility, "granted");
});

test("relays screenshot folder access: denied at start, granted after settings are sent again", async () => {
  const statusWith = (state: string): string =>
    JSON.stringify({
      type: "status",
      status: {
        clipCount: 0,
        permissions: { accessibility: "granted", screenRecording: "notGranted" },
        screenshotAccess: { state, folder: "/Users/me/Desktop" },
      },
    });
  const tote = start(
    dataDirWith({ afterHello: [statusWith("denied")], afterSet: [statusWith("granted")] }),
  );
  const denied = await next(
    tote,
    "status",
    (value) => value.helper?.screenshotAccess?.state === "denied",
  );
  assert.deepEqual(denied.helper?.screenshotAccess, {
    state: "denied",
    folder: "/Users/me/Desktop",
  });
  const granted = next(
    tote,
    "status",
    (value) => value.helper?.screenshotAccess?.state === "granted",
  );
  await tote.setSettings(custom);
  assert.equal((await granted).helper?.screenshotAccess?.folder, "/Users/me/Desktop");
});

test("a status with an unknown screenshot access state is a bad helper line", async () => {
  const bad = JSON.stringify({
    type: "status",
    status: {
      clipCount: 0,
      permissions: { accessibility: "granted", screenRecording: "granted" },
      screenshotAccess: { state: "prompting" },
    },
  });
  const tote = start(dataDirWith({ afterHello: [bad] }));
  assert.equal((await next(tote, "error")).code, "badHelperOutput");
  assert.equal(tote.status().helper?.screenshotAccess, undefined);
});

test("relays helper errors that answer no request", async () => {
  const line = JSON.stringify({
    type: "event.error",
    code: "internal",
    message: "store failed",
  });
  const tote = start(dataDirWith({ afterHello: [line] }));
  assert.deepEqual(await next(tote, "error"), {
    code: "internal",
    message: "store failed",
  });
});

test("a helper line that is not a protocol message is an error that never echoes the line", async () => {
  const tote = start(
    dataDirWith({
      afterHello: [
        "SECRET-CLIP not json",
        JSON.stringify({
          type: "status",
          status: { clipCount: "SECRET-CLIP" },
        }),
      ],
    }),
  );
  const errors: ToteEvents["error"][] = [];
  tote.on("error", (error) => errors.push(error));
  await until(() => errors.length === 2);
  assert.deepEqual(
    errors.map((error) => error.code),
    ["badHelperOutput", "badHelperOutput"],
  );
  for (const error of errors)
    assert.equal(error.message.includes("SECRET"), false, error.message);
  assert.match(errors[1]!.message, /\$\.status\.clipCount/);
  assert.equal(tote.status().state, "running");
});

test("restarts a helper that exits, and sends the settings again", async () => {
  const dataDir = dataDirWith({ crashRuns: 1 });
  const tote = start(dataDir, { settings: custom });
  const exited = next(tote, "error", (error) => error.code === "helperExited");
  const restarting = next(
    tote,
    "status",
    (status) => status.state === "restarting",
  );
  await exited;
  await restarting;
  await until(
    () =>
      readLog(dataDir).filter((entry) => entry.event === "start").length === 2,
  );
  await running(tote);
  assert.deepEqual(await tote.getSettings(), custom);
  const secondRun = readLog(dataDir).filter(
    (entry) => entry.run === 2 && entry.event === "received",
  );
  assert.equal(secondRun[0]?.type, "settings.set");
});

/** Kills the helper's first run and waits until run 2 is up. */
async function restartFirstRun(tote: Tote, dataDir: string): Promise<void> {
  process.kill(readLog(dataDir)[0]?.pid ?? 0, "SIGKILL");
  await until(
    () =>
      readLog(dataDir).filter((entry) => entry.event === "start").length === 2,
  );
  // Run 1 has exited by now, so "running" can only mean run 2.
  await running(tote);
}

function firstReceivedInRun2(dataDir: string): FakeLogEntry | undefined {
  return readLog(dataDir).find(
    (entry) => entry.run === 2 && entry.event === "received",
  );
}

// A host that paused capture must stay paused when the helper restarts: the
// settings sent after a restart are the latest from setSettings, not the
// ones startTote got.
const changed: Settings = { ...custom, paused: false, retention: "days90" };

test("settings changed with setSettings are the ones sent after a restart", async () => {
  const dataDir = dataDirWith();
  const tote = start(dataDir, { settings: custom });
  await running(tote);
  assert.deepEqual(await tote.setSettings(changed), changed);
  await restartFirstRun(tote, dataDir);
  // The fake answers in order, so once get is answered the set before it
  // is in the log.
  assert.deepEqual(await tote.getSettings(), changed);
  const first = firstReceivedInRun2(dataDir);
  assert.equal(first?.type, "settings.set");
  assert.deepEqual(first?.settings, changed);
});

test("a host that started with no settings gets its setSettings back after a restart", async () => {
  const dataDir = dataDirWith();
  const tote = start(dataDir);
  await running(tote);
  assert.deepEqual(await tote.setSettings(changed), changed);
  await restartFirstRun(tote, dataDir);
  // The fake answers in order, so once get is answered the set before it
  // is in the log.
  assert.deepEqual(await tote.getSettings(), changed);
  const first = firstReceivedInRun2(dataDir);
  assert.equal(first?.type, "settings.set");
  assert.deepEqual(first?.settings, changed);
});

// A host that paused capture must stay paused when the helper refuses a
// later settings.set and then restarts: the client re-sends the settings the
// helper last took, not the refused ones (which the new helper would refuse
// again, leaving it on its defaults, capture on).
test("settings the helper refused are not the ones sent after a restart", async () => {
  const dataDir = dataDirWith({ refuseSizeZero: true });
  const tote = start(dataDir);
  await running(tote);
  const accepted: Settings = { ...custom, paused: true };
  const refused: Settings = { ...custom, paused: false, maxItemSizeMB: 0 };
  assert.deepEqual(await tote.setSettings(accepted), accepted);
  await assert.rejects(tote.setSettings(refused), { code: "badSettings" });
  await restartFirstRun(tote, dataDir);
  // The fake answers in order, so once get is answered the set before it
  // is in the log.
  assert.deepEqual(await tote.getSettings(), accepted);
  const first = firstReceivedInRun2(dataDir);
  assert.equal(first?.type, "settings.set");
  assert.deepEqual(first?.settings, accepted);
});

test("waits longer before each restart while the helper keeps failing", async () => {
  const dataDir = dataDirWith({ crashRuns: 3 });
  const tote = start(dataDir, { timing: { backoffMs: [100, 300, 600] } });
  await until(
    () =>
      readLog(dataDir).filter((entry) => entry.event === "start").length === 4,
    30000,
  );
  await running(tote);
  const starts = readLog(dataDir)
    .filter((entry) => entry.event === "start")
    .map((entry) => entry.at ?? 0);
  const gaps = starts.slice(1).map((at, index) => at - starts[index]!);
  assert.ok(gaps[0]! >= 100, `first gap ${gaps[0]}`);
  assert.ok(gaps[1]! >= 300, `second gap ${gaps[1]}`);
  assert.ok(gaps[2]! >= 600, `third gap ${gaps[2]}`);
});

test("a helper that ran long enough is restarted with the first delay again", async () => {
  // Crashes on its first request: each run lives until a request arrives.
  // The second delay is 30 s, far from the 50 ms first delay, so a slow
  // process start under load cannot look like a back-off that was not reset.
  const dataDir = dataDirWith({ exitOnRequest: true });
  const tote = start(dataDir, {
    timing: { backoffMs: [50, 30000], stableMs: 300 },
  });
  await running(tote);
  await new Promise((resolve) => setTimeout(resolve, 400)); // longer than stableMs
  await assert.rejects(tote.getSettings(), { code: "helperExited" });
  await running(tote); // second run, after the first delay (50 ms)
  await new Promise((resolve) => setTimeout(resolve, 400));
  const beforeThird = Date.now();
  await assert.rejects(tote.getSettings(), { code: "helperExited" });
  await running(tote);
  assert.ok(Date.now() - beforeThird < 10000, "back-off was not reset");
});

test("a request made while the helper restarts is sent once it is back", async () => {
  const dataDir = dataDirWith({ crashRuns: 1 });
  const tote = start(dataDir, { timing: { backoffMs: [300] } });
  await next(tote, "status", (status) => status.state === "restarting");
  assert.deepEqual(await tote.getSettings(), {
    paused: false,
    retention: "days30",
    ignoredApps: [],
    skippedTypes: [],
    clickAction: "paste",
    screens: [],
    screenshotHistory: true,
  });
});

test("a helper with another protocol version is stopped and not restarted", async () => {
  const dataDir = dataDirWith({ protocolVersion: 99 });
  const tote = start(dataDir);
  const error = await next(tote, "error");
  assert.equal(error.code, "protocolMismatch");
  assert.match(error.message, /99/);
  await until(() => tote.status().state === "stopped");
  await new Promise((resolve) => setTimeout(resolve, 300));
  assert.equal(
    readLog(dataDir).filter((entry) => entry.event === "start").length,
    1,
  );
  await assert.rejects(tote.getSettings(), { code: "stopped" });
});

test("a helper that never says hello is killed and restarted", async () => {
  const dataDir = dataDirWith({ silent: true });
  const tote = start(dataDir, { timing: { helloTimeoutMs: 300 } });
  const error = await next(
    tote,
    "error",
    (value) => value.code === "helperTimedOut",
  );
  assert.match(error.message, /hello/);
  await until(
    () =>
      readLog(dataDir).filter((entry) => entry.event === "start").length >= 2,
  );
  const firstPid = readLog(dataDir)[0]?.pid ?? 0;
  await until(() => !isAlive(firstPid));
});

test("a helper that closed its stdin does not crash the host on write", async () => {
  // Without an "error" listener on the child's stdin, EPIPE here would be
  // an uncaught exception in the host process (and fail this test run).
  const tote = start(dataDirWith({ closeStdin: true }), {
    timing: { requestTimeoutMs: 300 },
  });
  await running(tote);
  await assert.rejects(tote.getSettings(), { code: "timedOut" });
  await assert.rejects(tote.getSettings(), { code: "timedOut" });
});

test("a request the helper never answers times out", async () => {
  const tote = start(dataDirWith({ ignoreRequests: true }), {
    timing: { requestTimeoutMs: 200 },
  });
  await running(tote);
  await assert.rejects(tote.getSettings(), { code: "timedOut" });
});

test("stop closes stdin, the helper exits, and nothing restarts it", async () => {
  const dataDir = dataDirWith();
  const tote = start(dataDir);
  await running(tote);
  const pid = readLog(dataDir)[0]?.pid ?? 0;
  const first = tote.stop();
  assert.equal(tote.stop(), first, "stop is idempotent");
  await first;
  assert.deepEqual(tote.status(), { state: "stopped", helper: null });
  assert.equal(isAlive(pid), false);
  assert.ok(readLog(dataDir).some((entry) => entry.event === "stdin-closed"));
  await new Promise((resolve) => setTimeout(resolve, 200));
  assert.equal(
    readLog(dataDir).filter((entry) => entry.event === "start").length,
    1,
  );
  await assert.rejects(tote.setSettings(custom), { code: "stopped" });
});

test("stop rejects requests still waiting for an answer", async () => {
  const tote = start(dataDirWith({ ignoreRequests: true }));
  await running(tote);
  const rejected = assert.rejects(tote.getSettings(), { code: "stopped" });
  await tote.stop();
  await rejected;
});

test("stop sends SIGTERM to a helper that ignores stdin closing", async () => {
  const dataDir = dataDirWith({ ignoreStdinClose: true });
  const tote = start(dataDir);
  await running(tote);
  await tote.stop();
  assert.ok(readLog(dataDir).some((entry) => entry.event === "sigterm"));
  assert.equal(isAlive(readLog(dataDir)[0]?.pid ?? 0), false);
});

test("stop kills a helper that ignores SIGTERM too", async () => {
  const dataDir = dataDirWith({ ignoreStdinClose: true, ignoreSigterm: true });
  const tote = start(dataDir);
  await running(tote);
  await tote.stop();
  assert.equal(isAlive(readLog(dataDir)[0]?.pid ?? 0), false);
});

test("stop during the back-off wait cancels the restart", async () => {
  const dataDir = dataDirWith({ crashRuns: 1 });
  const tote = start(dataDir, { timing: { backoffMs: [300] } });
  await next(tote, "status", (status) => status.state === "restarting");
  await tote.stop();
  await new Promise((resolve) => setTimeout(resolve, 500));
  assert.equal(
    readLog(dataDir).filter((entry) => entry.event === "start").length,
    1,
  );
});

test("a path to ToteHelper.app runs Contents/MacOS/ToteHelper", async () => {
  const app = path.join(root, "Bundle", "ToteHelper.app");
  mkdirSync(path.join(app, "Contents", "MacOS"), { recursive: true });
  symlinkSync(fakeHelper, path.join(app, "Contents", "MacOS", "ToteHelper"));
  const dataDir = dataDirWith();
  const tote = start(dataDir, { helperPath: app });
  await running(tote);
  assert.equal(readLog(dataDir).length > 0, true);
});

test("a helper that cannot start is reported and retried, and stop still works", async () => {
  const tote = start(dataDirWith(), {
    helperPath: path.join(root, "missing", "ToteHelper"),
  });
  const restarting = next(
    tote,
    "status",
    (status) => status.state === "restarting",
  );
  const error = await next(tote, "error");
  assert.equal(error.code, "helperFailedToStart");
  assert.match(error.message, /ENOENT/);
  await restarting;
  await tote.stop();
  assert.equal(tote.status().state, "stopped");
});

test("startTote refuses a relative dataDir or helperPath", () => {
  assert.throws(
    () => startToteWith({ helperPath: fakeHelper, dataDir: "tote" }, fast),
    {
      name: "ToteError",
      code: "badOptions",
    },
  );
  assert.throws(
    () => startToteWith({ helperPath: "ToteHelper.app", dataDir: root }, fast),
    {
      name: "ToteError",
      code: "badOptions",
    },
  );
});

test("startTote refuses start settings that do not match the schema", () => {
  const bad = { ...custom, clickAction: "explode" } as unknown as Settings;
  assert.throws(
    () =>
      startToteWith(
        { helperPath: fakeHelper, dataDir: root, settings: bad },
        fast,
      ),
    {
      name: "ToteError",
      code: "badSettings",
      message: "$.clickAction: expected one of paste, copy, found a string",
    },
  );
});

test("a refused start settings.set is reported as an error event", async () => {
  const tote = start(dataDirWith({ refuseSettings: true }), {
    settings: custom,
  });
  assert.deepEqual(await next(tote, "error"), {
    code: "badSettings",
    message: "fake: refused",
  });
});

// pasteboard.requestAccess (BUILD_PLAN.md S17): the host's "give access"
// button. The read itself is the helper's; the client only sends and waits.

test("requestPasteboardAccess sends the request and resolves with the helper's answer", async () => {
  const dataDir = dataDirWith({
    pasteboardAnswer: {
      result: "asked",
      pasteboardAccess: { state: "needsAccess", copiesNotSaved: 2 },
    },
  });
  const tote = start(dataDir);
  assert.deepEqual(await tote.requestPasteboardAccess(), {
    result: "asked",
    pasteboardAccess: { state: "needsAccess", copiesNotSaved: 2 },
  });
  assert.deepEqual(
    readLog(dataDir)
      .filter((entry) => entry.event === "received")
      .map((entry) => entry.type),
    ["pasteboard.requestAccess"],
  );
});

test("requestPasteboardAccess waits past the usual request limit while the macOS alert is open", async () => {
  const tote = start(dataDirWith({ pasteboardAnswerDelayMs: 400 }), {
    timing: { requestTimeoutMs: 100, pasteboardRequestTimeoutMs: 10000 },
  });
  await running(tote);
  const answer = await tote.requestPasteboardAccess();
  assert.equal(answer.result, "alreadyListed");
});

test("a pasteboard request the helper never answers times out after its own limit", async () => {
  // 200 ms against 30 s: far apart, so load cannot blur which limit ran.
  const tote = start(dataDirWith({ ignoreRequests: true }), {
    timing: { requestTimeoutMs: 30000, pasteboardRequestTimeoutMs: 200 },
  });
  await running(tote);
  const asked = Date.now();
  await assert.rejects(tote.requestPasteboardAccess(), { code: "timedOut" });
  const waited = Date.now() - asked;
  assert.ok(waited < 10000, `timed out after ${waited} ms, not its own 200 ms`);
});

test("a pasteboard request the helper refuses rejects with its code", async () => {
  const tote = start(dataDirWith({ refusePasteboardRequest: true }));
  await assert.rejects(tote.requestPasteboardAccess(), {
    name: "ToteError",
    code: "internal",
    message: "clipboard capture is not running",
  });
});

// Clear history (audit finding 1): the host's Settings button. The helper
// decides what goes; the client only sends and waits.

test("clearHistory sends history.clear and resolves with the number deleted", async () => {
  const dataDir = dataDirWith({ clearedCount: 12 });
  const tote = start(dataDir);
  assert.equal(await tote.clearHistory(), 12);
  assert.deepEqual(
    readLog(dataDir)
      .filter((entry) => entry.event === "received")
      .map((entry) => entry.type),
    ["history.clear"],
  );
});

test("a clear the helper refuses rejects with its code", async () => {
  const tote = start(dataDirWith({ refuseClear: true }));
  await assert.rejects(tote.clearHistory(), {
    name: "ToteError",
    code: "internal",
    message: "no clip history is open",
  });
});

test("an answer of the wrong kind rejects the request and is reported", async () => {
  const tote = start(dataDirWith({ answerGetWithPasteboardAccess: true }));
  await running(tote);
  const error = next(tote, "error", (event) => event.code === "badHelperOutput");
  await assert.rejects(tote.getSettings(), { code: "badHelperOutput" });
  assert.match((await error).message, /pasteboard\.access/);
});

// Host actions (BUILD_PLAN.md S16): the client sends the host's list after
// every start and relays the user's picks. It decides nothing about clips.

const hostActions: HostAction[] = [
  { id: "send-to-chat", label: "Send to chat", types: ["any"] },
  { id: "quick-note", label: "Quick note", types: ["text", "image"] },
];

function received(dataDir: string, run = 1): FakeLogEntry[] {
  return readLog(dataDir).filter(
    (entry) => entry.run === run && entry.event === "received",
  );
}

test("sends the host actions after hello, before the settings", async () => {
  const dataDir = dataDirWith();
  const tote = start(dataDir, { settings: custom, actions: hostActions });
  // The fake answers in order, so once this is answered both are logged.
  await tote.getSettings();
  const log = received(dataDir);
  assert.deepEqual(
    log.map((entry) => entry.type),
    ["actions.set", "settings.set", "settings.get"],
  );
  assert.deepEqual(log[0]?.actions, hostActions);
});

// R1: an action marked as a card button reaches the helper with its symbol
// and flag as the host wrote them. Which buttons show is the helper's rule.
test("card button fields reach the helper as given", async () => {
  const dataDir = dataDirWith();
  const withButtons: HostAction[] = [
    { id: "send-to-chat", label: "Send to chat", types: ["any"], symbol: "bubble.left", cardButton: true },
    { id: "attach", label: "Attach", types: ["image"], symbol: "paperclip", cardButton: false },
    { id: "quick-note", label: "Quick note", types: ["text", "image"] },
  ];
  const tote = start(dataDir, { settings: custom, actions: withButtons });
  await tote.getSettings();
  assert.deepEqual(received(dataDir)[0]?.actions, withButtons);
});

test("a host with no actions sends no actions.set", async () => {
  const dataDir = dataDirWith();
  const tote = start(dataDir, { settings: custom });
  await tote.getSettings();
  assert.equal(
    readLog(dataDir).some((entry) => entry.type === "actions.set"),
    false,
  );
});

test("an empty action list is sent, so the helper offers none", async () => {
  const dataDir = dataDirWith();
  const tote = start(dataDir, { actions: [] });
  await tote.getSettings();
  assert.deepEqual(received(dataDir)[0]?.actions, []);
});

test("a restarted helper gets the actions again, before the settings", async () => {
  const dataDir = dataDirWith();
  const tote = start(dataDir, { settings: custom, actions: hostActions });
  await running(tote);
  await restartFirstRun(tote, dataDir);
  await tote.getSettings();
  const log = received(dataDir, 2);
  assert.deepEqual(
    log.map((entry) => entry.type),
    ["actions.set", "settings.set", "settings.get"],
  );
  assert.deepEqual(log[0]?.actions, hostActions);
});

test("startTote refuses actions that do not match the schema, naming the field", () => {
  for (const [actions, message] of [
    [
      [{ id: "a", label: "A", types: ["sticker"] }],
      "$.actions[0].types[0]: expected one of any, text, link, image, file, color, code, json, found a string",
    ],
    [
      [hostActions[0], { id: "b", types: ["any"] }],
      "$.actions[1].label: expected a string, found nothing",
    ],
    [
      [{ id: "a", label: "A", types: ["any"], symbol: "bubble.left", cardButton: "yes" }],
      "$.actions[0].cardButton: expected a boolean, found a string",
    ],
    [
      [{ id: "a", label: "A", types: ["any"], symbol: 5, cardButton: true }],
      "$.actions[0].symbol: expected a string, found a number",
    ],
    ["send-to-chat", "$.actions: expected an array"],
  ] as const) {
    assert.throws(
      () =>
        startToteWith(
          {
            helperPath: fakeHelper,
            dataDir: root,
            actions: actions as unknown as HostAction[],
          },
          fast,
        ),
      { name: "ToteError", code: "badOptions", message },
    );
  }
});

test("actions the helper refuses are reported as an error event", async () => {
  const tote = start(dataDirWith({ refuseActions: true }), {
    actions: hostActions,
  });
  assert.deepEqual(await next(tote, "error"), {
    code: "badMessage",
    message: "fake: actions refused",
  });
  assert.equal(tote.status().state, "running");
});

test("relays a picked action with the clip's file paths as sent", async () => {
  const clip = {
    id: "12",
    kind: "file",
    text: "Report.pdf",
    paths: ["/Users/example/Report.pdf", "/Users/example/Notes.txt"],
    sourceApp: "com.apple.finder",
  };
  const line = JSON.stringify({
    type: "event.action",
    actionId: "send-to-chat",
    clip,
  });
  const tote = start(dataDirWith({ afterActions: [line] }), {
    actions: hostActions,
  });
  assert.deepEqual(await next(tote, "action"), { id: "send-to-chat", clip });
});

test("relays a picked image as its exported path", async () => {
  const clip = {
    id: "7",
    kind: "image",
    paths: ["/data/exports/clip-7.png"],
  };
  const line = JSON.stringify({ type: "event.action", actionId: "quick-note", clip });
  const tote = start(dataDirWith({ afterActions: [line] }), {
    actions: hostActions,
  });
  assert.deepEqual(await next(tote, "action"), { id: "quick-note", clip });
});

/** Clip text over the wire limit is a helper bug (AGENTS.md rule 4): the
 * client reports it and never passes the text on. */
test("an action whose clip text is over the limit is reported, not relayed", async () => {
  const line = JSON.stringify({
    type: "event.action",
    actionId: "send-to-chat",
    clip: { id: "1", kind: "text", text: "x".repeat(16385), paths: [] },
  });
  const tote = start(dataDirWith({ afterActions: [line] }), {
    actions: hostActions,
  });
  const actions: ToteEvents["action"][] = [];
  tote.on("action", (event) => actions.push(event));
  const error = await next(tote, "error");
  assert.equal(error.code, "badHelperOutput");
  assert.match(error.message, /\$\.clip\.text/);
  assert.equal(error.message.includes("xxxx"), false);
  await new Promise((resolve) => setTimeout(resolve, 100));
  assert.deepEqual(actions, []);
});

test("an actions answer to a settings request is a helper bug", async () => {
  const tote = start(dataDirWith({ answerGetWithActions: true }));
  await assert.rejects(tote.getSettings(), {
    name: "ToteError",
    code: "badHelperOutput",
  });
});
