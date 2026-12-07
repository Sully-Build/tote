import assert from "node:assert/strict";
import { mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import path from "node:path";
import { after, test } from "node:test";
import { fileURLToPath } from "node:url";

import { startToteWith, type Timing } from "../src/client.ts";
import type { Tote, ToteEvents } from "../src/index.ts";
import type {
  DefaultCategory,
  HostAction,
  Settings,
} from "../src/protocol.generated.ts";
import type { FakeLogEntry, FakeScenario } from "./fake-helper/fake-helper.ts";

// The host's default categories (R5) against the fake helper. The client
// only checks the list and sends it after every start; which defaults are
// added is the helper's decision (ToteCore's DefaultCategoryPlan tests).
//
// Wall-clock limits here only stop a hang, so they are long (ENV-4): a
// green run returns as soon as the event comes, and under load starting a
// node process can take seconds.

const fakeHelper = fileURLToPath(
  new URL("./fake-helper/fake-helper.ts", import.meta.url),
);
const root = mkdtempSync(path.join(tmpdir(), "tote-defaults-test-"));

const fast: Timing = {
  backoffMs: [50, 150, 400],
  stableMs: 5000,
  helloTimeoutMs: 10000,
  requestTimeoutMs: 10000,
  pasteboardRequestTimeoutMs: 10000,
  stopGraceMs: 400,
};

const settings: Settings = {
  paused: true,
  retention: "days7",
  ignoredApps: [],
  skippedTypes: [],
  clickAction: "paste",
  screens: [],
};

const hostActions: HostAction[] = [
  { id: "send-to-chat", label: "Send to chat", types: ["any"] },
];

const defaults: DefaultCategory[] = [
  { id: "prompts", name: "Prompts", color: "purple" },
  { id: "snippets", name: "Snippets", color: "teal" },
];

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

function received(dataDir: string, run = 1): FakeLogEntry[] {
  return readLog(dataDir).filter(
    (entry) => entry.run === run && entry.event === "received",
  );
}

const started: Tote[] = [];
after(async () => {
  await Promise.all(started.map((tote) => tote.stop()));
  rmSync(root, { recursive: true, force: true });
});

function start(
  dataDir: string,
  extra: {
    settings?: Settings;
    actions?: HostAction[];
    defaultCategories?: DefaultCategory[];
  } = {},
): Tote {
  const tote = startToteWith({ helperPath: fakeHelper, dataDir, ...extra }, fast);
  started.push(tote);
  return tote;
}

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

async function until(check: () => boolean, ms = 20000): Promise<void> {
  const end = Date.now() + ms;
  while (!check()) {
    if (Date.now() > end) throw new Error("condition not met in time");
    await new Promise((resolve) => setTimeout(resolve, 20));
  }
}

test("sends the default categories after the actions, before the settings", async () => {
  const dataDir = dataDirWith();
  const tote = start(dataDir, {
    settings,
    actions: hostActions,
    defaultCategories: defaults,
  });
  // The fake answers in order, so once this is answered all are logged.
  await tote.getSettings();
  const log = received(dataDir);
  assert.deepEqual(
    log.map((entry) => entry.type),
    ["actions.set", "defaultCategories.set", "settings.set", "settings.get"],
  );
  assert.deepEqual(log[1]?.categories, defaults);
});

test("a host with no default categories sends none", async () => {
  const dataDir = dataDirWith();
  const tote = start(dataDir, { settings });
  await tote.getSettings();
  assert.equal(
    readLog(dataDir).some((entry) => entry.type === "defaultCategories.set"),
    false,
  );
});

test("names are sent as given; the helper cleans them as it stores them", async () => {
  const dataDir = dataDirWith();
  const spaced: DefaultCategory[] = [
    { id: "bugs", name: "  Bug \n reports ", color: "red" },
  ];
  const tote = start(dataDir, { defaultCategories: spaced });
  await tote.getSettings();
  assert.deepEqual(received(dataDir)[0]?.categories, spaced);
});

test("a restarted helper gets the default categories again", async () => {
  const dataDir = dataDirWith();
  const tote = start(dataDir, { settings, defaultCategories: defaults });
  await tote.getSettings();
  process.kill(readLog(dataDir)[0]?.pid ?? 0, "SIGKILL");
  await until(
    () =>
      readLog(dataDir).filter((entry) => entry.event === "start").length === 2,
  );
  // Run 1 has exited by now, so "running" can only mean run 2.
  await until(() => tote.status().state === "running");
  await tote.getSettings();
  const log = received(dataDir, 2);
  assert.deepEqual(
    log.map((entry) => entry.type),
    ["defaultCategories.set", "settings.set", "settings.get"],
  );
  assert.deepEqual(log[0]?.categories, defaults);
});

test("default categories the helper refuses are reported as an error event", async () => {
  const tote = start(dataDirWith({ refuseDefaultCategories: true }), {
    defaultCategories: defaults,
  });
  assert.deepEqual(await next(tote, "error"), {
    code: "badMessage",
    message: "fake: default categories refused",
  });
  assert.equal(tote.status().state, "running");
});

/**
 * Starts Tote with a list it must refuse. If `startTote` takes it (a
 * broken check), the client it returns is stopped at once, so the test
 * fails in a second instead of leaving a helper that keeps the run alive.
 */
function startRefused(categories: unknown): void {
  const tote = startToteWith(
    {
      helperPath: fakeHelper,
      dataDir: dataDirWith(),
      defaultCategories: categories as DefaultCategory[],
    },
    fast,
  );
  void tote.stop();
}

const tooMany = Array.from({ length: 13 }, (_, index) => ({
  id: `d${index}`,
  name: `Name ${index}`,
  color: "blue",
}));

for (const [name, categories, message] of [
  ["not a list", "prompts", "$.defaultCategories: expected an array"],
  ["13 defaults", tooMany, "$.defaultCategories: at most 12 defaults"],
  [
    "an unknown colour",
    [{ id: "a", name: "A", color: "#ff0000" }],
    "$.defaultCategories[0].color: expected one of red, orange, yellow, green, teal, blue, purple, pink, found a string",
  ],
  [
    "no colour",
    [defaults[0], { id: "b", name: "B" }],
    "$.defaultCategories[1].color: expected one of red, orange, yellow, green, teal, blue, purple, pink, found nothing",
  ],
  [
    "an empty id",
    [{ id: "", name: "A", color: "red" }],
    "$.defaultCategories[0].id: must not be empty",
  ],
  [
    "an id of 101 characters",
    [{ id: "i".repeat(101), name: "A", color: "red" }],
    "$.defaultCategories[0].id: at most 100 characters",
  ],
  [
    "the same id twice",
    [defaults[0], defaults[1], { id: "prompts", name: "Other", color: "red" }],
    "$.defaultCategories[2].id: used by an earlier default",
  ],
  [
    "an empty name",
    [{ id: "a", name: "", color: "red" }],
    "$.defaultCategories[0].name: must have text",
  ],
  [
    "a blank name",
    [{ id: "a", name: " \n\t ", color: "red" }],
    "$.defaultCategories[0].name: must have text",
  ],
  [
    "a name of 33 characters",
    [{ id: "a", name: "n".repeat(33), color: "red" }],
    "$.defaultCategories[0].name: at most 32 characters",
  ],
  [
    "a name of 33 emoji",
    [{ id: "a", name: "👍🏽".repeat(33), color: "red" }],
    "$.defaultCategories[0].name: at most 32 characters",
  ],
  [
    "a huge blank name",
    [{ id: "a", name: " ".repeat(5000) + "A", color: "red" }],
    "$.defaultCategories[0].name: at most 32 characters",
  ],
  [
    "the same name twice, case aside",
    [defaults[0], { id: "b", name: " PROMPTS", color: "red" }],
    "$.defaultCategories[1].name: used by an earlier default",
  ],
] as const) {
  test(`startTote refuses default categories with ${name}, naming the field`, () => {
    assert.throws(() => startRefused(categories), {
      name: "ToteError",
      code: "badOptions",
      message,
    });
  });
}

for (const [name, categories] of [
  ["none", []],
  ["12 defaults", tooMany.slice(0, 12)],
  ["a name of 32 characters with blank ends", [{ id: "a", name: ` ${"n".repeat(32)}\n`, color: "red" }]],
  ["a name of 32 emoji", [{ id: "a", name: "👍🏽".repeat(32), color: "red" }]],
  ["an id of 100 characters", [{ id: "i".repeat(100), name: "A", color: "red" }]],
] as const) {
  test(`startTote takes default categories with ${name}`, async () => {
    const tote = start(dataDirWith(), {
      defaultCategories: categories as unknown as DefaultCategory[],
    });
    await tote.stop();
  });
}

test("a refusal never repeats the host's id or name", () => {
  for (const categories of [
    [
      { id: "secret-id", name: "One", color: "red" },
      { id: "secret-id", name: "Two", color: "red" },
    ],
    [
      { id: "a", name: "Secret name", color: "red" },
      { id: "b", name: "secret NAME", color: "red" },
    ],
  ]) {
    assert.throws(
      () => startRefused(categories),
      (error: Error) => !error.message.toLowerCase().includes("secret"),
    );
  }
});
