import assert from "node:assert/strict";
import { test } from "node:test";

// The package's runtime surface is small on purpose: one function to start
// Tote, the error class requests reject with, and the protocol version.
// Everything else is types. Internals (startToteWith, timings) stay private.
test("package entry exports only startTote, ToteError and PROTOCOL_VERSION", async () => {
  const entry = (await import("../src/index.ts")) as Record<string, unknown>;
  assert.deepEqual(Object.keys(entry).sort(), [
    "PROTOCOL_VERSION",
    "ToteError",
    "startTote",
  ]);
  assert.equal(typeof entry["startTote"], "function");
});
