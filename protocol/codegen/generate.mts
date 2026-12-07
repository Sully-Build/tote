// Generates the Swift and TypeScript protocol types from
// protocol/tote.schema.json (AGENTS.md, architecture rule 3).
//
//   node protocol/codegen/generate.mts            write the generated files
//   node protocol/codegen/generate.mts --check    exit 1 if any is stale
//   --root <dir>                                  repo root (default: this repo)
//
// `--check` is what CI runs (`npm run protocol:check`): a schema change
// without regenerated files, or a hand edit to a generated file, fails the
// gate instead of letting Swift and TypeScript drift apart.

import { spawnSync } from "node:child_process";
import { mkdirSync, readFileSync, writeFileSync } from "node:fs";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";

import { readModel } from "./model.mts";
import { swiftSource } from "./swift.mts";
import { typescriptSource } from "./typescript.mts";

export const schemaPath = "protocol/tote.schema.json";
export const swiftPath = "Sources/ToteCore/Protocol/ToteProtocol.generated.swift";
export const typescriptPath = "npm/src/protocol.generated.ts";

/** Time limit for `swift format`, so a wedged toolchain cannot hang the gate. */
const swiftFormatTimeoutMs = 120_000;

export interface GeneratedFile {
  path: string;
  content: string;
}

/**
 * Runs the toolchain's swift-format with its default configuration, the
 * same one `swift format lint --strict` checks in the gate. Emulating its
 * line breaking by hand would break as soon as a new field made a line long.
 */
function swiftFormat(source: string, root: string): string {
  const result = spawnSync("swift", ["format", "format", "--assume-filename", join(root, swiftPath), "-"], {
    input: source,
    encoding: "utf8",
    timeout: swiftFormatTimeoutMs,
    maxBuffer: 16 * 1024 * 1024,
  });
  if (result.error) throw new Error(`swift format could not run: ${result.error.message}`);
  if (result.status !== 0) {
    throw new Error(`swift format failed (exit ${result.status}):\n${result.stderr}`);
  }
  return result.stdout;
}

/** The files the schema at `root` generates, with their expected content. */
export function generatedFiles(root: string): GeneratedFile[] {
  const schema: unknown = JSON.parse(readFileSync(join(root, schemaPath), "utf8"));
  const model = readModel(schema);
  return [
    { path: swiftPath, content: swiftFormat(swiftSource(model, schemaPath), root) },
    { path: typescriptPath, content: typescriptSource(model, schemaPath) },
  ];
}

function readOrNull(path: string): string | null {
  try {
    return readFileSync(path, "utf8");
  } catch {
    return null;
  }
}

/** Paths (relative to `root`) whose content on disk differs from the schema. */
export function staleFiles(root: string): string[] {
  return generatedFiles(root)
    .filter((file) => readOrNull(join(root, file.path)) !== file.content)
    .map((file) => file.path);
}

function main(argv: string[]): number {
  let check = false;
  let root = resolve(dirname(fileURLToPath(import.meta.url)), "../..");
  for (let i = 0; i < argv.length; i++) {
    const arg = argv[i];
    if (arg === "--check") check = true;
    else if (arg === "--root" && argv[i + 1] !== undefined) root = resolve(argv[++i]!);
    else {
      console.error(`unknown argument: ${arg}\nusage: generate.mts [--check] [--root <dir>]`);
      return 2;
    }
  }

  if (check) {
    const stale = staleFiles(root);
    if (stale.length > 0) {
      console.error(`protocol:check: generated files are stale:\n${stale.map((p) => `  ${p}`).join("\n")}`);
      console.error("Run `npm run protocol:generate` and commit the result.");
      return 1;
    }
    console.log(`protocol:check: generated files match ${schemaPath}`);
    return 0;
  }

  for (const file of generatedFiles(root)) {
    const target = join(root, file.path);
    if (readOrNull(target) === file.content) continue;
    mkdirSync(dirname(target), { recursive: true });
    writeFileSync(target, file.content);
    console.log(`wrote ${file.path}`);
  }
  return 0;
}

if (process.argv[1] !== undefined && resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
  try {
    process.exitCode = main(process.argv.slice(2));
  } catch (error) {
    console.error(error instanceof Error ? `${error.name}: ${error.message}` : error);
    process.exitCode = 1;
  }
}
