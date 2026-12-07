import assert from "node:assert/strict";
import { test } from "node:test";

import { LineReader } from "../src/lines.ts";

const bytes = (text: string): Buffer => Buffer.from(text, "utf8");

test("one item per line, split across chunks", () => {
  const reader = new LineReader(100);
  assert.deepEqual(reader.push(bytes('{"a":1}\n{"b"')), [{ line: '{"a":1}' }]);
  assert.deepEqual(reader.push(bytes(":2}")), []);
  assert.deepEqual(reader.push(bytes("\n")), [{ line: '{"b":2}' }]);
});

test("a character split across chunks stays whole", () => {
  const reader = new LineReader(100);
  const line = bytes('"é😀"');
  assert.deepEqual(reader.push(line.subarray(0, 3)), []);
  assert.deepEqual(
    reader.push(Buffer.concat([line.subarray(3), bytes("\n")])),
    [{ line: '"é😀"' }],
  );
});

test("blank lines and carriage returns are ignored", () => {
  const reader = new LineReader(100);
  assert.deepEqual(reader.push(bytes("\n\r\n{}\r\n")), [{ line: "{}" }]);
});

test("a line over the cap is reported once and skipped to its newline", () => {
  const reader = new LineReader(8);
  assert.deepEqual(reader.push(bytes("123456")), []);
  assert.deepEqual(reader.push(bytes("789")), [{ tooLong: true }]);
  assert.deepEqual(reader.push(bytes("00000000000")), []);
  assert.deepEqual(reader.push(bytes("0\n{}\n")), [{ line: "{}" }]);
});

test("exactly the cap is a line; one more in one chunk is too long", () => {
  const reader = new LineReader(4);
  assert.deepEqual(reader.push(bytes("1234\n12345\n{}\n")), [
    { line: "1234" },
    { tooLong: true },
    { line: "{}" },
  ]);
});
