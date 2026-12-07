// Emits the TypeScript types and decoders for the protocol. The decoders are
// what keeps the thin client honest: a line from the helper is only trusted
// after it passes them. They follow the same rules as Swift's synthesized
// Codable (see swift.mts): `null` or a missing key means "absent" for an
// optional field, unknown keys are dropped, and anything else that does not
// match the schema throws a ProtocolDecodeError.

import { type Def, type EnumDef, type FieldType, type Model, type ObjectDef, type UnionDef, versionDoc, wrap } from "./model.mts";

const docWidth = 76;
/** Prettier's default print width; long lines are broken the way it would. */
const lineWidth = 80;

/** `export type Name = A | B;`, one member per line when it is too long. */
function unionType(name: string, members: string[]): string[] {
  const oneLine = `export type ${name} = ${members.join(" | ")};`;
  if (oneLine.length <= lineWidth) return [oneLine];
  return [`export type ${name} =`, ...members.map((m, i) => `  | ${m}${i === members.length - 1 ? ";" : ""}`)];
}

function doc(text: string, indent: string): string[] {
  const lines = wrap(text, docWidth - indent.length - 3);
  if (lines.length === 1) return [`${indent}/** ${lines[0]} */`];
  return [`${indent}/**`, ...lines.map((line) => `${indent} * ${line}`), `${indent} */`];
}

function tsType(type: FieldType): string {
  switch (type.kind) {
    case "string":
      return "string";
    case "integer":
      return "number";
    case "boolean":
      return "boolean";
    case "ref":
      return type.name;
    case "array": {
      const items = tsType(type.items);
      return `${items}[]`;
    }
  }
}

/** An expression that decodes `value` at `path` as `type`. */
function reader(type: FieldType, value: string, path: string): string {
  switch (type.kind) {
    case "string":
      return type.maxLength === undefined
        ? `readString(${value}, ${path})`
        : `readString(${value}, ${path}, ${type.maxLength})`;
    case "integer":
      return `readInteger(${value}, ${path})`;
    case "boolean":
      return `readBoolean(${value}, ${path})`;
    case "ref":
      return `decode${type.name}(${value}, ${path})`;
    case "array":
      return `readArray(${value}, ${path}, ${itemReader(type.items)})`;
  }
}

/** A function `(value, path) => T` that decodes one array element. */
function itemReader(type: FieldType): string {
  switch (type.kind) {
    case "string":
      return "readString";
    case "integer":
      return "readInteger";
    case "boolean":
      return "readBoolean";
    case "ref":
      return `decode${type.name}`;
    case "array":
      return `(item: unknown, itemPath: string) => ${reader(type, "item", "itemPath")}`;
  }
}

function lowerFirst(name: string): string {
  return name[0]!.toLowerCase() + name.slice(1);
}

function objectDef(def: ObjectDef): string[] {
  const fieldLines = def.fields.flatMap((f) => [
    ...doc(f.description, "  "),
    `  ${f.name}${f.required ? "" : "?"}: ${tsType(f.type)};`,
  ]);
  const typeLines =
    def.messageType === undefined ? [] : ["  /** Message type. */", `  type: ${JSON.stringify(def.messageType)};`];

  const decodeLines: string[] = [];
  if (def.messageType !== undefined) {
    decodeLines.push(`    type: readLiteral(object["type"], \`\${path}.type\`, ${JSON.stringify(def.messageType)}),`);
  }
  for (const f of def.fields) {
    const value = `object[${JSON.stringify(f.name)}]`;
    const read = reader(f.type, value, `\`\${path}.${f.name}\``);
    if (f.required) {
      decodeLines.push(`    ${f.name}: ${read},`);
      continue;
    }
    const oneLine = `    ...(${value} == null ? {} : { ${f.name}: ${read} }),`;
    decodeLines.push(
      oneLine.length <= lineWidth
        ? oneLine
        : [`    ...(${value} == null`, "      ? {}", `      : { ${f.name}: ${read} }),`].join("\n"),
    );
  }

  return [
    ...doc(def.description, ""),
    `export interface ${def.name} {`,
    ...typeLines,
    ...fieldLines,
    "}",
    "",
    ...doc(`Checks that \`value\` is a valid ${def.name} and returns a copy with only its known fields.`, ""),
    `export function decode${def.name}(value: unknown, path = "$"): ${def.name} {`,
    "  const object = readObject(value, path);",
    "  return {",
    ...decodeLines,
    "  };",
    "}",
  ];
}

function enumDef(def: EnumDef): string[] {
  const valuesName = `${lowerFirst(def.name)}Values`;
  return [
    ...doc(def.description, ""),
    ...unionType(def.name, def.values.map((v) => JSON.stringify(v))),
    "",
    `/** Every ${def.name}, in schema order. */`,
    `export const ${valuesName}: readonly ${def.name}[] = [${def.values.map((v) => JSON.stringify(v)).join(", ")}];`,
    "",
    ...doc(`Checks that \`value\` is a valid ${def.name}.`, ""),
    `export function decode${def.name}(value: unknown, path = "$"): ${def.name} {`,
    `  return readEnum(value, path, ${valuesName});`,
    "}",
  ];
}

function unionDef(def: UnionDef, objects: Map<string, ObjectDef>): string[] {
  const members = def.members.map((name) => ({ name, type: objects.get(name)!.messageType! }));
  return [
    ...doc(def.description, ""),
    ...unionType(def.name, members.map((m) => m.name)),
    "",
    ...doc(`Checks that \`value\` is a valid ${def.name} and returns a copy with only its known fields.`, ""),
    `export function decode${def.name}(value: unknown, path = "$"): ${def.name} {`,
    "  const object = readObject(value, path);",
    '  switch (object["type"]) {',
    ...members.flatMap((m) => [
      `    case ${JSON.stringify(m.type)}:`,
      `      return decode${m.name}(object, path);`,
    ]),
    "    default:",
    `      return fail(\`\${path}.type\`, "a ${def.name} type", object["type"]);`,
    "  }",
    "}",
  ];
}

function definition(def: Def, objects: Map<string, ObjectDef>): string[] {
  switch (def.kind) {
    case "object":
      return objectDef(def);
    case "enum":
      return enumDef(def);
    case "union":
      return unionDef(def, objects);
  }
}

const runtime = `/**
 * Thrown by the decode functions when a value does not match the schema.
 * The message names the path of the bad field and the kind of value found,
 * never the value itself: values can be clipboard content, and errors end
 * up in logs (AGENTS.md, rule 7).
 */
export class ProtocolDecodeError extends Error {
  override name = "ProtocolDecodeError";
  /** Where the bad field is, for example "$.status.clipCount". */
  readonly path: string;

  /** \`found\` describes the kind of value found, never the value itself. */
  constructor(path: string, expected: string, found: string) {
    super(\`\${path}: expected \${expected}, found \${found}\`);
    this.path = path;
  }
}

function kindOf(value: unknown): string {
  if (value === undefined) return "nothing";
  if (value === null) return "null";
  if (Array.isArray(value)) return "an array";
  if (typeof value === "number" && !Number.isSafeInteger(value)) return "a non-integer number";
  return \`a \${typeof value}\`;
}

function fail(path: string, expected: string, found: unknown): never {
  throw new ProtocolDecodeError(path, expected, kindOf(found));
}

function readObject(value: unknown, path: string): Record<string, unknown> {
  if (typeof value !== "object" || value === null || Array.isArray(value)) {
    return fail(path, "an object", value);
  }
  return value as Record<string, unknown>;
}

/** maxLength counts UTF-16 code units (\`length\`), the same unit Swift's \`utf16.count\` checks. */
function readString(value: unknown, path: string, maxLength?: number): string {
  if (typeof value !== "string") return fail(path, "a string", value);
  if (maxLength !== undefined && value.length > maxLength) {
    throw new ProtocolDecodeError(path, \`at most \${maxLength} UTF-16 code units\`, "a longer string");
  }
  return value;
}

/** Integers beyond 2^53 cannot cross JSON into JavaScript exactly, so they are refused. */
function readInteger(value: unknown, path: string): number {
  return typeof value === "number" && Number.isSafeInteger(value) ? value : fail(path, "an integer", value);
}

function readBoolean(value: unknown, path: string): boolean {
  return typeof value === "boolean" ? value : fail(path, "a boolean", value);
}

function readArray<T>(value: unknown, path: string, item: (value: unknown, path: string) => T): T[] {
  if (!Array.isArray(value)) return fail(path, "an array", value);
  return value.map((element: unknown, index) => item(element, \`\${path}[\${index}]\`));
}

function readLiteral<T extends string>(value: unknown, path: string, literal: T): T {
  return value === literal ? literal : fail(path, JSON.stringify(literal), value);
}

function readEnum<T extends string>(value: unknown, path: string, values: readonly T[]): T {
  const found = values.find((candidate) => candidate === value);
  return found ?? fail(path, \`one of \${values.join(", ")}\`, value);
}`;

/** The complete TypeScript module. */
export function typescriptSource(model: Model, schemaPath: string): string {
  const objects = new Map<string, ObjectDef>();
  for (const def of model.defs) if (def.kind === "object") objects.set(def.name, def);
  const blocks = [
    [
      `// Generated from ${schemaPath} by protocol/codegen. Do not edit:`,
      "// change the schema and run `npm run protocol:generate`.",
      "//",
      ...wrap(`${model.title}. ${model.description}`, docWidth).map((line) => `// ${line}`),
    ],
    [
      ...doc(versionDoc, ""),
      `export const PROTOCOL_VERSION = ${model.version};`,
    ],
    ...model.defs.map((def) => definition(def, objects)),
    [runtime],
  ];
  return blocks.map((block) => block.join("\n")).join("\n\n") + "\n";
}
