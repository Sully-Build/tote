// Smoke test of the real helper (BUILD_PLAN.md S7), run by scripts/check.sh.
//
// Builds ToteHelper.app (debug) into a temp folder, checks the bundle
// (LSUIElement, bundle id, signature), then starts its executable the way a
// host does and speaks the protocol to it over stdio. It runs the helper
// with --headless: no windows, no pasteboard, no permission reads, so it is
// safe on any machine. npm tests never use the real helper; this is the one
// place the real stdio loop runs.
//
// Usage: node scripts/helper-smoke.mts
import { execFileSync, spawn } from "node:child_process";
import { existsSync, mkdtempSync, readFileSync, rmSync } from "node:fs";
import { tmpdir } from "node:os";
import path from "node:path";
import { fileURLToPath } from "node:url";

import {
  PROTOCOL_VERSION,
  decodeHelperMessage,
  type HelperMessage,
  type HostMessage,
  type Settings,
} from "../npm/src/protocol.generated.ts";

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const work = mkdtempSync(path.join(tmpdir(), "tote-helper-smoke-"));
const failures: string[] = [];
// Tote.version in ToteCore is kept in step with the npm package version.
const version = (
  JSON.parse(readFileSync(path.join(root, "npm", "package.json"), "utf8")) as {
    version: string;
  }
).version;

function check(ok: boolean, what: string): void {
  console.log(`${ok ? "ok  " : "FAIL"} ${what}`);
  if (!ok) failures.push(what);
}

function same(a: unknown, b: unknown): boolean {
  return JSON.stringify(a) === JSON.stringify(b);
}

interface Result {
  code: number | null;
  lines: string[];
}

/** Runs the helper with `args`, writes `input`, closes stdin, and waits for it to exit (at most `ms`). */
function runHelper(
  executable: string,
  args: string[],
  input: string[],
  ms = 10000,
): Promise<Result> {
  return new Promise((resolve, reject) => {
    // stderr goes straight to the gate's output, so a failure shows the
    // helper's own reason. The helper logs no clipboard content (rule 7).
    const child = spawn(executable, args, {
      stdio: ["pipe", "pipe", "inherit"],
    });
    let out = "";
    child.stdout.setEncoding("utf8");
    child.stdout.on("data", (chunk: string) => (out += chunk));
    const timer = setTimeout(() => {
      child.kill("SIGKILL");
      reject(new Error(`helper did not exit within ${ms} ms`));
    }, ms);
    child.on("error", (error) => {
      clearTimeout(timer);
      reject(error);
    });
    child.on("exit", (code) => {
      clearTimeout(timer);
      resolve({ code, lines: out.split("\n").filter((line) => line !== "") });
    });
    child.stdin.on("error", () => {});
    for (const line of input) child.stdin.write(line + "\n");
    child.stdin.end();
  });
}

interface SignalResult {
  code: number | null;
  signal: NodeJS.Signals | null;
  sawHello: boolean;
}

/**
 * Starts the helper, waits for its hello, then sends `signal` with stdin
 * still open (the client's fallback when a helper does not exit after its
 * stdin closes), and waits for it to exit (at most `ms`).
 */
function signalHelper(
  executable: string,
  args: string[],
  signal: NodeJS.Signals,
  ms = 10000,
): Promise<SignalResult> {
  return new Promise((resolve, reject) => {
    const child = spawn(executable, args, {
      stdio: ["pipe", "pipe", "inherit"],
    });
    let sawHello = false;
    child.stdout.setEncoding("utf8");
    child.stdout.on("data", (chunk: string) => {
      if (!sawHello && chunk.includes('"hello"')) {
        sawHello = true;
        child.kill(signal);
      }
    });
    const timer = setTimeout(() => {
      child.kill("SIGKILL");
      reject(new Error(`helper did not exit within ${ms} ms of ${signal}`));
    }, ms);
    child.on("error", (error) => {
      clearTimeout(timer);
      reject(error);
    });
    child.on("exit", (code, exitSignal) => {
      clearTimeout(timer);
      resolve({ code, signal: exitSignal, sawHello });
    });
    child.stdin.on("error", () => {});
  });
}

const line = (message: HostMessage): string => JSON.stringify(message);

const custom: Settings = {
  paused: true,
  retention: "days7",
  maxItemSizeMB: 20,
  ignoredApps: ["com.example.vault"],
  skippedTypes: ["public.png"],
  clickAction: "copy",
  screens: [{ screenId: "UUID-1", mode: "off" }],
};

const defaults: Settings = {
  paused: false,
  retention: "days30",
  ignoredApps: [],
  skippedTypes: [],
  clickAction: "paste",
  screens: [],
  shortcuts: {
    openNotch: { key: "v", modifiers: ["control", "command"] },
    pasteRecent: { modifiers: ["control", "command"] },
  },
  screenshotHistory: false,
};

try {
  const output = execFileSync(
    path.join(root, "scripts", "build-helper-app.sh"),
    [path.join(work, "out")],
    {
      env: { ...process.env, TOTE_HELPER_CONFIG: "debug" },
      encoding: "utf8",
      stdio: ["ignore", "pipe", "inherit"],
      timeout: 600000,
    },
  );
  const app = output.trim().split("\n").at(-1) ?? "";
  const plist = path.join(app, "Contents", "Info.plist");
  const plistValue = (key: string): string =>
    execFileSync("plutil", ["-extract", key, "raw", plist], {
      encoding: "utf8",
    }).trim();

  check(
    plistValue("LSUIElement") === "true",
    "bundle: LSUIElement is true (no Dock icon)",
  );
  check(
    plistValue("CFBundleIdentifier") === "com.sully-build.tote.helper",
    "bundle: stable bundle id",
  );
  check(
    plistValue("CFBundleExecutable") === "ToteHelper",
    "bundle: executable is ToteHelper",
  );
  let signed = true;
  try {
    execFileSync("codesign", ["--verify", "--strict", app], {
      stdio: "ignore",
    });
  } catch {
    signed = false;
  }
  check(signed, "bundle: signature verifies");

  const executable = path.join(app, "Contents", "MacOS", "ToteHelper");
  const dataDir = path.join(work, "data", "nested");
  const result = await runHelper(
    executable,
    ["--headless", "--data-dir", dataDir],
    [
      line({ type: "settings.get", id: "r1" }),
      "SECRET-CLIP not json",
      line({ type: "settings.set", id: "r2", settings: custom }),
      line({ type: "settings.get", id: "r3" }),
    ],
  );
  const messages: HelperMessage[] = [];
  for (const text of result.lines) {
    try {
      messages.push(decodeHelperMessage(JSON.parse(text)));
    } catch (error) {
      check(false, `helper line decodes (${String(error)})`);
    }
  }
  const expected: HelperMessage[] = [
    { type: "hello", protocolVersion: PROTOCOL_VERSION, toteVersion: version },
    {
      type: "status",
      status: {
        clipCount: 0,
        permissions: {
          accessibility: "notGranted",
          screenRecording: "notGranted",
        },
      },
    },
    { type: "settings", replyTo: "r1", settings: defaults },
    { type: "event.error", code: "badMessage", message: "$: not valid JSON" },
    { type: "settings", replyTo: "r2", settings: custom },
    { type: "settings", replyTo: "r3", settings: custom },
  ];
  for (const [index, want] of expected.entries()) {
    check(
      same(messages[index], want),
      `stdio: message ${index + 1} is ${want.type}`,
    );
  }
  check(
    messages.length === expected.length,
    `stdio: exactly ${expected.length} messages`,
  );
  check(
    !result.lines.join("\n").includes("SECRET"),
    "stdio: a bad line is never echoed",
  );
  check(result.code === 0, "stdio: exits 0 when stdin closes");
  check(existsSync(dataDir), "data dir: created with its parents");

  // S18: SIGTERM (and SIGINT) take the same clean exit as a closed stdin,
  // so a running text capture ends with the helper (onExit) instead of
  // the process dying under it.
  for (const signal of ["SIGTERM", "SIGINT"] as const) {
    const ended = await signalHelper(
      executable,
      ["--headless", "--data-dir", dataDir],
      signal,
    );
    check(
      ended.sawHello && ended.code === 0 && ended.signal === null,
      `${signal} with stdin open: exits 0 on its own (got ${ended.signal ?? `code ${ended.code}`})`,
    );
  }

  console.log(
    "(the next stderr line is expected: the helper refuses no arguments)",
  );
  const noArgs = await runHelper(executable, [], []);
  check(noArgs.code === 64, "started without --data-dir: exits 64 at once");
} catch (error) {
  check(
    false,
    `smoke test ran (${error instanceof Error ? error.message : String(error)})`,
  );
} finally {
  rmSync(work, { recursive: true, force: true });
}

if (failures.length > 0) {
  console.log(`helper smoke: ${failures.length} failed`);
  process.exit(1);
}
console.log("helper smoke: passed");
