import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { test } from "node:test";

import {
  PROTOCOL_VERSION,
  ProtocolDecodeError,
  decodeHelperMessage,
  decodeHostMessage,
  decodeSettingsGetMessage,
  type HelperMessage,
  type HostMessage,
} from "../src/protocol.generated.ts";

// Round-trip proof for the protocol (BUILD_PLAN.md, S1). The fixtures in
// protocol/fixtures are shared with Tests/ToteCoreTests/ProtocolTests.swift.
// Both languages decode every fixture to the same value they build by hand,
// and encode that value back to the same JSON. So a line the Swift helper
// writes decodes here, and a line this client writes decodes in Swift. If a
// generator change makes the two sides disagree, one of the two tests fails.

const protocolDir = new URL("../../protocol/", import.meta.url);

interface Fixture {
  name: string;
  direction: "host" | "helper";
  message: unknown;
  encodesAs?: unknown;
}

function readJSON(path: string): unknown {
  return JSON.parse(readFileSync(new URL(path, protocolDir), "utf8"));
}

const valid = readJSON("fixtures/valid.json") as Fixture[];
const invalid = readJSON("fixtures/invalid.json") as Fixture[];

/** JSON text with object keys sorted, so key order never fails a test. */
function canonical(value: unknown): string {
  return JSON.stringify(value, (_key, inner: unknown) => {
    if (inner === null || typeof inner !== "object" || Array.isArray(inner)) {
      return inner;
    }
    const sorted: Record<string, unknown> = {};
    for (const key of Object.keys(inner).sort()) {
      sorted[key] = (inner as Record<string, unknown>)[key];
    }
    return sorted;
  });
}

// The value each valid fixture must decode to. Kept in step with the
// `expected` table in ProtocolTests.swift.
const hostExpected: Record<string, HostMessage> = {
  "settings.get": { type: "settings.get", id: "r1" },
  "settings.set": {
    type: "settings.set",
    id: "r2",
    settings: {
      paused: false,
      retention: "days30",
      maxItemSizeMB: 250,
      ignoredApps: ["com.agilebits.onepassword7", "com.apple.keychainaccess"],
      skippedTypes: ["com.example.secret"],
      clickAction: "paste",
      screens: [
        { screenId: "37D8832A-2D66-02CA-B9F7-8F30A301B230", mode: "off" },
        { screenId: "0E6F2B9C-41A1-4C2B-9E55-1D7C3A0F8B11", mode: "pill" },
      ],
      screenshotHistory: true,
    },
  },
  "settings.set without a size limit": {
    type: "settings.set",
    id: "r3",
    settings: { paused: true, retention: "forever", ignoredApps: [], skippedTypes: [], clickAction: "copy", screens: [] },
  },
  "settings.set with a null size limit": {
    type: "settings.set",
    id: "r4",
    settings: { paused: true, retention: "days7", ignoredApps: [], skippedTypes: [], clickAction: "copy", screens: [] },
  },
  "settings.set with shortcuts": {
    type: "settings.set",
    id: "r6",
    settings: {
      paused: false,
      retention: "days30",
      ignoredApps: [],
      skippedTypes: [],
      clickAction: "paste",
      screens: [],
      shortcuts: {
        openNotch: { key: "v", modifiers: ["control", "command"] },
        pasteRecent: { modifiers: ["control", "option", "shift"] },
      },
    },
  },
  "settings.set with every shortcut off": {
    type: "settings.set",
    id: "r7",
    settings: {
      paused: false,
      retention: "days30",
      ignoredApps: [],
      skippedTypes: [],
      clickAction: "copy",
      screens: [],
      shortcuts: {},
    },
  },
  "settings.set with an unknown field": {
    type: "settings.set",
    id: "r5",
    settings: { paused: false, retention: "days90", ignoredApps: [], skippedTypes: [], clickAction: "paste", screens: [] },
  },
  "pasteboard.requestAccess": { type: "pasteboard.requestAccess", id: "r6" },
  "actions.set": {
    type: "actions.set",
    id: "r8",
    actions: [
      { id: "send-to-chat", label: "Send to chat", types: ["any"] },
      { id: "quick-note", label: "Quick note", types: ["text", "image"] },
    ],
  },
  "actions.set with no actions": { type: "actions.set", id: "r9", actions: [] },
  "actions.set with card buttons": {
    type: "actions.set",
    id: "r12",
    actions: [
      { id: "send-to-chat", label: "Send to chat", types: ["any"], symbol: "bubble.left", cardButton: true },
      { id: "attach", label: "Attach", types: ["image"], symbol: "paperclip", cardButton: false },
      { id: "quick-note", label: "Quick note", types: ["text"], cardButton: true },
    ],
  },
  "settings.set with a theme": {
    type: "settings.set",
    id: "r10",
    settings: {
      paused: false,
      retention: "days30",
      ignoredApps: [],
      skippedTypes: [],
      clickAction: "paste",
      screens: [],
      theme: { accent: "#2a9d8f", fontFamily: "Avenir Next", cornerRadius: 8 },
    },
  },
  "settings.set with an empty theme": {
    type: "settings.set",
    id: "r11",
    settings: {
      paused: false,
      retention: "days30",
      ignoredApps: [],
      skippedTypes: [],
      clickAction: "paste",
      screens: [],
      theme: {},
    },
  },
  "settings.set with the secret checks off": {
    type: "settings.set",
    id: "r30",
    settings: {
      paused: false,
      retention: "days30",
      ignoredApps: [],
      skippedTypes: [],
      skipSecrets: false,
      clickAction: "paste",
      screens: [],
    },
  },
  "defaultCategories.set": {
    type: "defaultCategories.set",
    id: "r12",
    categories: [
      { id: "prompts", name: "Prompts", color: "purple" },
      { id: "snippets", name: "Snippets", color: "teal" },
    ],
  },
  "defaultCategories.set with no categories": {
    type: "defaultCategories.set",
    id: "r13",
    categories: [],
  },
  "history.clear": { type: "history.clear", id: "r9" },
};

const helperExpected: Record<string, HelperMessage> = {
  hello: { type: "hello", protocolVersion: 1, toteVersion: "0.0.0" },
  status: {
    type: "status",
    status: { clipCount: 42, permissions: { accessibility: "granted", screenRecording: "notGranted" } },
  },
  "status with paste and shortcut state": {
    type: "status",
    status: {
      clipCount: 3,
      permissions: { accessibility: "notGranted", screenRecording: "notGranted" },
      needsAccessibility: true,
      shortcuts: { openNotch: "on", pasteRecent: "clash" },
    },
  },
  settings: {
    type: "settings",
    replyTo: "r1",
    settings: {
      paused: false,
      retention: "days15",
      maxItemSizeMB: 1,
      ignoredApps: [],
      skippedTypes: [],
      clickAction: "paste",
      screens: [],
    },
  },
  defaultCategories: {
    type: "defaultCategories",
    replyTo: "r12",
    added: ["snippets"],
  },
  "event.action": {
    type: "event.action",
    actionId: "send-to-chat",
    clip: {
      id: "c7",
      kind: "image",
      paths: ["/Users/me/Library/Application Support/Sully/tote/blobs/ab12.png"],
      sourceApp: "com.apple.Safari",
    },
  },
  "event.action with text": {
    type: "event.action",
    actionId: "quick-note",
    clip: {
      id: "c8",
      kind: "text",
      text: 'naïve café "quoted" line one\nline two 東京 🧳 / \\',
      paths: [],
      tags: ["error", "stackTrace"],
    },
  },
  "event.action with text at the limit": {
    type: "event.action",
    actionId: "quick-note",
    clip: { id: "c9", kind: "text", text: "a".repeat(16382) + "🧳", paths: [] },
  },
  "event.error": {
    type: "event.error",
    code: "badSettings",
    message: "maxItemSizeMB must be from 1 to 250",
    replyTo: "r2",
  },
  "event.error without a request": { type: "event.error", code: "internal", message: "store unavailable" },
  "status with pasteboard access": {
    type: "status",
    status: {
      clipCount: 0,
      permissions: { accessibility: "notGranted", screenRecording: "notGranted" },
      pasteboardAccess: { state: "needsAccess", copiesNotSaved: 3 },
    },
  },
  "status with screenshot access denied": {
    type: "status",
    status: {
      clipCount: 0,
      permissions: { accessibility: "notGranted", screenRecording: "notGranted" },
      screenshotAccess: { state: "denied", folder: "/Users/me/Desktop" },
    },
  },
  "status with screenshot history off": {
    type: "status",
    status: {
      clipCount: 2,
      permissions: { accessibility: "granted", screenRecording: "granted" },
      screenshotAccess: { state: "notNeeded" },
    },
  },
  "pasteboard.access": {
    type: "pasteboard.access",
    replyTo: "r6",
    result: "asked",
    pasteboardAccess: { state: "denied", copiesNotSaved: 0 },
  },
  actions: {
    type: "actions",
    replyTo: "r8",
    actions: [{ id: "quick-note", label: "Quick note", types: ["text", "image"] }],
  },
  "actions with a card button": {
    type: "actions",
    replyTo: "r12",
    actions: [{ id: "send-to-chat", label: "Send to chat", types: ["any"], symbol: "bubble.left", cardButton: true }],
  },
  "event.action with files": {
    type: "event.action",
    actionId: "send-to-chat",
    clip: {
      id: "12",
      kind: "file",
      text: "Report.pdf",
      paths: ["/Users/example/Report.pdf", "/Users/example/Notes.txt"],
      sourceApp: "com.apple.finder",
    },
  },
  "history.cleared": { type: "history.cleared", replyTo: "r9", deleted: 42 },
};

function decode(fixture: Fixture): HostMessage | HelperMessage {
  return fixture.direction === "host" ? decodeHostMessage(fixture.message) : decodeHelperMessage(fixture.message);
}

function expectedFor(fixture: Fixture): HostMessage | HelperMessage | undefined {
  return fixture.direction === "host" ? hostExpected[fixture.name] : helperExpected[fixture.name];
}

/** The `type` const of each message in a union, read from the schema itself. */
function messageTypes(union: "HostMessage" | "HelperMessage"): string[] {
  const schema = readJSON("tote.schema.json") as {
    $defs: Record<string, { oneOf?: { $ref: string }[]; properties?: { type?: { const?: string } } }>;
  };
  return (schema.$defs[union]?.oneOf ?? []).map((ref) => {
    const name = ref.$ref.replace("#/$defs/", "");
    const type = schema.$defs[name]?.properties?.type?.const;
    assert.ok(type, `${name} has no type const`);
    return type;
  });
}

test("PROTOCOL_VERSION matches the schema", () => {
  const schema = readJSON("tote.schema.json") as { "x-protocol-version": number };
  assert.equal(PROTOCOL_VERSION, schema["x-protocol-version"]);
});

test("every message type has a valid fixture", () => {
  for (const [direction, union] of [
    ["host", "HostMessage"],
    ["helper", "HelperMessage"],
  ] as const) {
    const covered = new Set(
      valid
        .filter((f) => f.direction === direction)
        .map((f) => (f.message as { type: string }).type),
    );
    for (const type of messageTypes(union)) {
      assert.ok(covered.has(type), `no ${direction} fixture for "${type}"`);
    }
  }
});

test("every valid fixture has an expected value, and no expected value is unused", () => {
  const names = valid.map((f) => `${f.direction}:${f.name}`).sort();
  const expected = [
    ...Object.keys(hostExpected).map((n) => `host:${n}`),
    ...Object.keys(helperExpected).map((n) => `helper:${n}`),
  ].sort();
  assert.deepEqual(names, expected);
});

for (const fixture of valid) {
  test(`valid: ${fixture.name} decodes to the expected value`, () => {
    assert.deepEqual(decode(fixture), expectedFor(fixture));
  });

  test(`valid: ${fixture.name} encodes back to the fixture`, () => {
    const value = expectedFor(fixture);
    assert.ok(value);
    const line = JSON.stringify(value);
    assert.ok(!line.includes("\n"), "a message must fit on one line");
    assert.equal(canonical(JSON.parse(line)), canonical(fixture.encodesAs ?? fixture.message));
  });
}

for (const fixture of invalid) {
  test(`invalid: ${fixture.name} is rejected`, () => {
    assert.throws(() => decode(fixture), ProtocolDecodeError);
  });
}

test("a decode error names the path of the bad field", () => {
  assert.throws(
    () =>
      decodeHelperMessage({
        type: "status",
        status: { clipCount: 1, permissions: { accessibility: "granted" } },
      }),
    { name: "ProtocolDecodeError", message: /status\.permissions\.screenRecording/ },
  );
});

test("a decode error never echoes the bad value", () => {
  // Values can be clipboard content, and errors end up in logs (AGENTS.md,
  // rule 7). Only paths and expected types may appear in the message.
  assert.throws(
    () =>
      decodeHelperMessage({
        type: "event.action",
        actionId: "send-to-chat",
        clip: { id: "c1", kind: "secret-value-123", paths: [] },
      }),
    (error: unknown) => {
      assert.ok(error instanceof ProtocolDecodeError);
      assert.ok(!error.message.includes("secret-value-123"), error.message);
      return true;
    },
  );
});

test("a message decoded on its own still refuses a line of another type", () => {
  assert.throws(() => decodeSettingsGetMessage({ type: "settings.set", id: "r1" }), {
    name: "ProtocolDecodeError",
    message: /^\$\.type: /,
  });
});
