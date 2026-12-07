#!/usr/bin/env node
// The fake helper for npm tests (BUILD_PLAN.md S7). It speaks the real
// stdio protocol, with the generated types, but touches no clipboard, screen
// or permission. Tests start it as `helperPath`, exactly as a host starts the
// real ToteHelper: `fake-helper.ts --data-dir <dir>`.
//
// Behaviour comes from <dataDir>/fake-helper.json (a FakeScenario), so each
// test picks its own with its own temp dir. Every start, line received and
// signal is appended to <dataDir>/fake-helper.log, one JSON object per line,
// so tests can check what the helper saw.
import {
  appendFileSync,
  closeSync,
  existsSync,
  readFileSync,
  writeFileSync,
} from "node:fs";
import path from "node:path";

import {
  PROTOCOL_VERSION,
  decodeHostMessage,
  type DefaultCategory,
  type HelperMessage,
  type HostAction,
  type PasteboardAccessMessage,
  type Settings,
  type Status,
} from "../../src/protocol.generated.ts";

export interface FakeScenario {
  /** The first N runs exit with code 1 right after hello and status. */
  crashRuns?: number;
  /** Sent in hello instead of PROTOCOL_VERSION. */
  protocolVersion?: number;
  /** Never write hello (hangs at start). */
  silent?: boolean;
  /** Read requests but never answer them. */
  ignoreRequests?: boolean;
  /** Answer settings.set with event.error badSettings. */
  refuseSettings?: boolean;
  /**
   * Answer a settings.set whose maxItemSizeMB is 0 with event.error
   * badSettings and keep the settings in force, as the real helper's
   * SettingsCheck does. Other settings are accepted.
   */
  refuseSizeZero?: boolean;
  /** Raw lines written after hello and status. */
  afterHello?: string[];
  /** Raw lines written after each settings.set answer. */
  afterSet?: string[];
  /** Keep running after stdin closes (tests the client's SIGTERM). */
  ignoreStdinClose?: boolean;
  /** Ignore SIGTERM too (tests the client's SIGKILL). */
  ignoreSigterm?: boolean;
  /**
   * Close stdin right after hello but keep running, so the host's next
   * write fails with EPIPE.
   */
  closeStdin?: boolean;
  /** Exit with code 1 when a request arrives, before answering it. */
  exitOnRequest?: boolean;
  /** The answer to pasteboard.requestAccess. Default: alreadyListed, allowed. */
  pasteboardAnswer?: Omit<PasteboardAccessMessage, "type" | "replyTo">;
  /** Wait this long before answering pasteboard.requestAccess (the macOS alert). */
  pasteboardAnswerDelayMs?: number;
  /** Answer pasteboard.requestAccess with event.error internal (no capture). */
  refusePasteboardRequest?: boolean;
  /** Answer settings.get with a pasteboard.access message (a helper bug). */
  answerGetWithPasteboardAccess?: boolean;
  /** Answer settings.get with an actions message (a helper bug). */
  answerGetWithActions?: boolean;
  /** Answer actions.set with event.error badMessage, as the real helper does for a bad list. */
  refuseActions?: boolean;
  /** Raw lines written after each actions.set answer (for example the user's pick). */
  afterActions?: string[];
  /** The number history.clear answers with. Default 0. */
  clearedCount?: number;
  /** Answer history.clear with event.error internal (no history open). */
  refuseClear?: boolean;
  /** Answer defaultCategories.set with event.error badMessage, as the real helper does for a bad list. */
  refuseDefaultCategories?: boolean;
}

export interface FakeLogEntry {
  run: number;
  event: "start" | "received" | "stdin-closed" | "sigterm";
  args?: string[];
  pid?: number;
  at?: number;
  type?: string;
  id?: string;
  /** For a received settings.set: the settings it carried. */
  settings?: Settings;
  /** For a received actions.set: the actions it carried. */
  actions?: HostAction[];
  /** For a received defaultCategories.set: the defaults it carried. */
  categories?: DefaultCategory[];
}

const args = process.argv.slice(2);
const dataDirIndex = args.indexOf("--data-dir");
const dataDir = dataDirIndex === -1 ? undefined : args[dataDirIndex + 1];
if (dataDir === undefined) {
  process.stderr.write("fake-helper: missing --data-dir\n");
  process.exit(64);
}

const scenarioPath = path.join(dataDir, "fake-helper.json");
const scenario: FakeScenario = existsSync(scenarioPath)
  ? (JSON.parse(readFileSync(scenarioPath, "utf8")) as FakeScenario)
  : {};
const runsPath = path.join(dataDir, "fake-helper.runs");
const run =
  (existsSync(runsPath) ? Number(readFileSync(runsPath, "utf8")) : 0) + 1;
writeFileSync(runsPath, String(run));

function log(entry: Omit<FakeLogEntry, "run">): void {
  appendFileSync(
    path.join(dataDir!, "fake-helper.log"),
    JSON.stringify({ run, ...entry }) + "\n",
  );
}

function write(message: HelperMessage | string): void {
  process.stdout.write(
    (typeof message === "string" ? message : JSON.stringify(message)) + "\n",
  );
}

log({ event: "start", args, pid: process.pid, at: Date.now() });

let actions: HostAction[] = [];
let settings: Settings = {
  paused: false,
  retention: "days30",
  ignoredApps: [],
  skippedTypes: [],
  clickAction: "paste",
  screens: [],
  screenshotHistory: true,
};
const defaultPasteboardAnswer: Omit<PasteboardAccessMessage, "type" | "replyTo"> = {
  result: "alreadyListed",
  pasteboardAccess: { state: "allowed", copiesNotSaved: 0 },
};
const status: Status = {
  clipCount: 0,
  permissions: { accessibility: "notGranted", screenRecording: "notGranted" },
};

process.on("SIGTERM", () => {
  log({ event: "sigterm" });
  if (!scenario.ignoreSigterm) process.exit(0);
});

if (!scenario.silent) {
  write({
    type: "hello",
    protocolVersion: scenario.protocolVersion ?? PROTOCOL_VERSION,
    toteVersion: "fake",
  });
  write({ type: "status", status });
  for (const line of scenario.afterHello ?? []) write(line);
  if (run <= (scenario.crashRuns ?? 0)) process.exit(1);
}

if (scenario.closeStdin) {
  closeSync(0); // the pipe's only read end: the host's writes now fail
  setInterval(() => {}, 1000); // stay alive until a signal
} else {
  readStdin();
}

function readStdin(): void {
  let buffered = "";
  process.stdin.setEncoding("utf8");
  process.stdin.on("data", (chunk: string) => {
    buffered += chunk;
    let newline = buffered.indexOf("\n");
    while (newline !== -1) {
      handle(buffered.slice(0, newline));
      buffered = buffered.slice(newline + 1);
      newline = buffered.indexOf("\n");
    }
  });
  process.stdin.on("end", () => {
    log({ event: "stdin-closed" });
    if (scenario.ignoreStdinClose) {
      setInterval(() => {}, 1000); // stay alive until a signal
    } else {
      process.exit(0);
    }
  });
}

function handle(line: string): void {
  let message;
  try {
    message = decodeHostMessage(JSON.parse(line));
  } catch {
    log({ event: "received", type: "invalid" });
    write({
      type: "event.error",
      code: "badMessage",
      message: "fake: bad line",
    });
    return;
  }
  log({
    event: "received",
    type: message.type,
    id: message.id,
    ...(message.type === "settings.set" ? { settings: message.settings } : {}),
    ...(message.type === "actions.set" ? { actions: message.actions } : {}),
    ...(message.type === "defaultCategories.set"
      ? { categories: message.categories }
      : {}),
  });
  if (scenario.exitOnRequest) process.exit(1);
  if (scenario.ignoreRequests) return;
  switch (message.type) {
    case "settings.get":
      if (scenario.answerGetWithPasteboardAccess) {
        write({ type: "pasteboard.access", replyTo: message.id, ...defaultPasteboardAnswer });
        break;
      }
      if (scenario.answerGetWithActions) {
        write({ type: "actions", replyTo: message.id, actions });
        break;
      }
      write({ type: "settings", replyTo: message.id, settings });
      break;
    case "settings.set":
      if (
        scenario.refuseSettings ||
        (scenario.refuseSizeZero && message.settings.maxItemSizeMB === 0)
      ) {
        write({
          type: "event.error",
          code: "badSettings",
          message: "fake: refused",
          replyTo: message.id,
        });
        break;
      }
      settings = message.settings;
      write({ type: "settings", replyTo: message.id, settings });
      for (const extra of scenario.afterSet ?? []) write(extra);
      break;
    case "actions.set":
      if (scenario.refuseActions) {
        write({
          type: "event.error",
          code: "badMessage",
          message: "fake: actions refused",
          replyTo: message.id,
        });
        break;
      }
      actions = message.actions;
      write({ type: "actions", replyTo: message.id, actions });
      for (const extra of scenario.afterActions ?? []) write(extra);
      break;
    case "defaultCategories.set":
      // The fake keeps no record of seen ids: that is the real helper's
      // store (ToteCore tests). It answers as for a first start.
      if (scenario.refuseDefaultCategories) {
        write({
          type: "event.error",
          code: "badMessage",
          message: "fake: default categories refused",
          replyTo: message.id,
        });
        break;
      }
      write({
        type: "defaultCategories",
        replyTo: message.id,
        added: message.categories.map((category) => category.id),
      });
      break;
    case "pasteboard.requestAccess": {
      if (scenario.refusePasteboardRequest) {
        write({
          type: "event.error",
          code: "internal",
          message: "clipboard capture is not running",
          replyTo: message.id,
        });
        break;
      }
      const answer: HelperMessage = {
        type: "pasteboard.access",
        replyTo: message.id,
        ...(scenario.pasteboardAnswer ?? defaultPasteboardAnswer),
      };
      setTimeout(() => write(answer), scenario.pasteboardAnswerDelayMs ?? 0);
      break;
    }
    case "history.clear":
      if (scenario.refuseClear) {
        write({
          type: "event.error",
          code: "internal",
          message: "no clip history is open",
          replyTo: message.id,
        });
        break;
      }
      write({
        type: "history.cleared",
        replyTo: message.id,
        deleted: scenario.clearedCount ?? 0,
      });
      break;
  }
}
