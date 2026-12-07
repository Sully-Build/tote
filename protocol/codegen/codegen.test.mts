import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { copyFileSync, existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { dirname, join, resolve } from "node:path";
import { after, describe, test } from "node:test";
import { fileURLToPath } from "node:url";

import { generatedFiles, schemaPath, swiftPath, typescriptPath } from "./generate.mts";
import { SchemaError, caseName, readModel, wrap } from "./model.mts";

const here = dirname(fileURLToPath(import.meta.url));
const repoRoot = resolve(here, "../..");
const generateScript = join(here, "generate.mts");

const scratch = mkdtempSync(join(tmpdir(), "tote-codegen-test-"));
after(() => rmSync(scratch, { recursive: true, force: true }));

let copies = 0;
const fresh = generatedFiles(repoRoot);

/**
 * A temp repo root holding this repo's schema (and swift-format config, if
 * any) plus freshly generated files. The files are generated here rather
 * than copied, so these tests prove the generator and stay green when the
 * committed files are stale; catching that is protocol:check's job.
 */
function copyOfRepo(): string {
  const root = join(scratch, `repo-${++copies}`);
  for (const path of [schemaPath, ".swift-format"]) {
    if (!existsSync(join(repoRoot, path))) continue;
    mkdirSync(dirname(join(root, path)), { recursive: true });
    copyFileSync(join(repoRoot, path), join(root, path));
  }
  for (const file of fresh) {
    mkdirSync(dirname(join(root, file.path)), { recursive: true });
    writeFileSync(join(root, file.path), file.content);
  }
  return root;
}

function run(...args: string[]): { status: number | null; stdout: string; stderr: string } {
  const result = spawnSync(process.execPath, [generateScript, ...args], { encoding: "utf8", timeout: 180_000 });
  if (result.error) throw result.error;
  return { status: result.status, stdout: result.stdout, stderr: result.stderr };
}

function realSchema(): Record<string, unknown> {
  return JSON.parse(readFileSync(join(repoRoot, schemaPath), "utf8")) as Record<string, unknown>;
}

describe("protocol:check", () => {
  test("passes when the generated files match the schema", () => {
    const result = run("--check", "--root", copyOfRepo());
    assert.equal(result.status, 0, result.stderr);
  });

  test("fails, naming both files, when the schema changed but nothing was regenerated", () => {
    const root = copyOfRepo();
    const schema = realSchema();
    const defs = schema["$defs"] as Record<string, { properties: Record<string, unknown> }>;
    defs["Status"]!.properties["pausedSince"] = { type: "string", description: "When capture was paused." };
    writeFileSync(join(root, schemaPath), JSON.stringify(schema, null, 2));

    const result = run("--check", "--root", root);
    assert.equal(result.status, 1);
    assert.match(result.stderr, /stale/);
    assert.ok(result.stderr.includes(swiftPath), result.stderr);
    assert.ok(result.stderr.includes(typescriptPath), result.stderr);
  });

  test("fails, naming only that file, when a generated file was edited by hand", () => {
    const root = copyOfRepo();
    const target = join(root, typescriptPath);
    writeFileSync(target, readFileSync(target, "utf8").replace("readonly path: string;", "path: string;"));

    const result = run("--check", "--root", root);
    assert.equal(result.status, 1);
    assert.ok(result.stderr.includes(typescriptPath), result.stderr);
    assert.ok(!result.stderr.includes(swiftPath), result.stderr);
  });

  test("fails when a generated file is missing", () => {
    const root = copyOfRepo();
    rmSync(join(root, swiftPath));

    const result = run("--check", "--root", root);
    assert.equal(result.status, 1);
    assert.ok(result.stderr.includes(swiftPath), result.stderr);
  });

  test("fails with the schema error when the schema is invalid", () => {
    const root = copyOfRepo();
    const schema = realSchema();
    (schema["$defs"] as Record<string, Record<string, unknown>>)["Status"]!["minProperties"] = 1;
    writeFileSync(join(root, schemaPath), JSON.stringify(schema));

    const result = run("--check", "--root", root);
    assert.equal(result.status, 1);
    assert.match(result.stderr, /SchemaError: \$defs\.Status: keyword "minProperties" is not supported/);
  });
});

describe("protocol:generate", () => {
  test("rewrites stale files so the check passes, and a second run changes nothing", () => {
    const root = copyOfRepo();
    rmSync(join(root, swiftPath));
    writeFileSync(join(root, typescriptPath), "// stale\n");

    const first = run("--root", root);
    assert.equal(first.status, 0, first.stderr);
    assert.match(first.stdout, /wrote Sources\/ToteCore/);
    assert.match(first.stdout, /wrote npm\/src/);

    assert.equal(run("--check", "--root", root).status, 0);
    const second = run("--root", root);
    assert.equal(second.status, 0, second.stderr);
    assert.equal(second.stdout, "");
  });

  test("refuses unknown arguments", () => {
    assert.equal(run("--chekc").status, 2);
  });

  test("output is the same on every run", () => {
    assert.deepEqual(generatedFiles(repoRoot), fresh);
  });
});

/** The smallest schema readModel accepts: one union with one message. */
function minimal(): Record<string, any> {
  return {
    title: "T",
    description: "D.",
    "x-protocol-version": 1,
    $defs: {
      In: { description: "U.", oneOf: [{ $ref: "#/$defs/Ping" }] },
      Ping: {
        description: "P.",
        type: "object",
        properties: {
          type: { const: "ping", description: "Message type." },
          id: { type: "string", description: "Id." },
        },
        required: ["type", "id"],
      },
    },
  };
}

describe("readModel", () => {
  test("accepts the real schema", () => {
    const model = readModel(realSchema());
    assert.ok(model.defs.some((def) => def.kind === "union" && def.name === "HostMessage"));
  });

  test("accepts the minimal schema", () => {
    assert.equal(readModel(minimal()).defs.length, 2);
  });

  test("keeps maxLength on a string field", () => {
    const schema = minimal();
    schema.$defs.Ping.properties.id.maxLength = 64;
    const ping = readModel(schema).defs.find((def) => def.name === "Ping");
    assert.ok(ping?.kind === "object");
    assert.deepEqual(ping.fields[0]?.type, { kind: "string", maxLength: 64 });
  });

  // One row per rule. Each mutation breaks exactly one rule of the subset.
  const rejected: [name: string, mutate: (schema: Record<string, any>) => void, error: RegExp][] = [
    ["unknown root keyword", (s) => (s["oneOf"] = []), /keyword "oneOf" is not supported/],
    ["missing protocol version", (s) => delete s["x-protocol-version"], /x-protocol-version/],
    ["zero protocol version", (s) => (s["x-protocol-version"] = 0), /x-protocol-version/],
    ["def without description", (s) => delete s.$defs.Ping.description, /Ping: needs a non-empty "description"/],
    [
      "property without description",
      (s) => delete s.$defs.Ping.properties.id.description,
      /properties\.id: needs a non-empty "description"/,
    ],
    ["unsupported keyword on a property", (s) => (s.$defs.Ping.properties.id.minLength = 9), /"minLength"/],
    [
      "maxLength on a non-string",
      (s) => (s.$defs.Ping.properties.n = { type: "integer", maxLength: 9, description: "x" }),
      /"maxLength"/,
    ],
    ["maxLength of zero", (s) => (s.$defs.Ping.properties.id.maxLength = 0), /maxLength must be a whole number from 1/],
    ["fractional maxLength", (s) => (s.$defs.Ping.properties.id.maxLength = 1.5), /maxLength must be a whole number from 1/],
    [
      "maxLength on array items",
      (s) => (s.$defs.Ping.properties.ids = { type: "array", items: { type: "string", maxLength: 9 }, description: "x" }),
      /"maxLength"/,
    ],
    ["number type", (s) => (s.$defs.Ping.properties.id.type = "number"), /type must be string, integer/],
    ["nullable type list", (s) => (s.$defs.Ping.properties.id.type = ["string", "null"]), /type must be/],
    ["array without items", (s) => (s.$defs.Ping.properties.id = { type: "array", description: "x" }), /"items"/],
    ["unknown $ref", (s) => (s.$defs.Ping.properties.id = { $ref: "#/$defs/Nope", description: "x" }), /unknown def "Nope"/],
    [
      "field that refers to a union",
      (s) => (s.$defs.Ping.properties.id = { $ref: "#/$defs/In", description: "x" }),
      /may not refer to the message union/,
    ],
    ["snake_case property", (s) => (s.$defs.Ping.properties.my_id = { type: "string", description: "x" }), /lowerCamelCase/],
    ["Swift keyword property", (s) => (s.$defs.Ping.properties.default = { type: "string", description: "x" }), /reserved name/],
    ["lowercase def name", (s) => (s.$defs.ping = s.$defs.Ping), /UpperCamelCase/],
    ["reserved def name", (s) => (s.$defs.String = { description: "x", type: "string", enum: ["a"] }), /reserved name/],
    ["required property not defined", (s) => s.$defs.Ping.required.push("nope"), /"nope" is not defined/],
    ["type without const", (s) => (s.$defs.Ping.properties.type = { type: "string", description: "x" }), /discriminator/],
    ["bad message type", (s) => (s.$defs.Ping.properties.type.const = "Ping!"), /discriminator/],
    ["optional type", (s) => (s.$defs.Ping.required = ["id"]), /"type" must be required/],
    [
      "union member without type",
      (s) => {
        delete s.$defs.Ping.properties.type;
        s.$defs.Ping.required = ["id"];
      },
      /must be an object with a "type" const/,
    ],
    [
      "duplicate message type in a union",
      (s) => {
        s.$defs.Pong = structuredClone(s.$defs.Ping);
        s.$defs.In.oneOf.push({ $ref: "#/$defs/Pong" });
      },
      /"ping" appears twice/,
    ],
    [
      "message in no union",
      (s) => {
        s.$defs.Pong = structuredClone(s.$defs.Ping);
        s.$defs.Pong.properties.type.const = "pong";
      },
      /Pong: a message must be listed in a oneOf union/,
    ],
    ["empty enum", (s) => (s.$defs.Kind = { description: "x", type: "string", enum: [] }), /non-empty "enum"/],
    ["enum value with a dash", (s) => (s.$defs.Kind = { description: "x", type: "string", enum: ["a-b"] }), /lowerCamelCase/],
    ["duplicate enum value", (s) => (s.$defs.Kind = { description: "x", type: "string", enum: ["a", "a"] }), /twice/],
  ];

  for (const [name, mutate, error] of rejected) {
    test(`rejects: ${name}`, () => {
      const schema = minimal();
      mutate(schema);
      assert.throws(() => readModel(schema), (thrown: unknown) => {
        assert.ok(thrown instanceof SchemaError, String(thrown));
        assert.match(thrown.message, error);
        return true;
      });
    });
  }
});

describe("helpers", () => {
  test("caseName turns a message type into a Swift case", () => {
    const rows: [string, string][] = [
      ["hello", "hello"],
      ["settings.get", "settingsGet"],
      ["event.action", "eventAction"],
      ["a.bC.d", "aBCD"],
    ];
    for (const [input, output] of rows) assert.equal(caseName(input), output);
  });

  test("wrap keeps lines within the width and keeps every word", () => {
    const text = "one two three four five six seven eight nine ten eleven twelve";
    const lines = wrap(text, 14);
    assert.ok(lines.every((line) => line.length <= 14), lines.join("|"));
    assert.equal(lines.join(" "), text);
  });
});
