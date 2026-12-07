// Reads protocol/tote.schema.json into a small model that the Swift and
// TypeScript emitters share. Only a narrow JSON Schema subset is accepted:
// every keyword outside it is refused, because an emitter that silently
// ignores a keyword (say `minimum`) would let the schema promise a check that
// neither side makes.

export type FieldType =
  /** maxLength counts UTF-16 code units, as JavaScript's `length` does. */
  | { kind: "string"; maxLength?: number }
  | { kind: "integer" }
  | { kind: "boolean" }
  | { kind: "ref"; name: string }
  | { kind: "array"; items: FieldType };

export interface Field {
  name: string;
  description: string;
  type: FieldType;
  required: boolean;
}

export interface ObjectDef {
  kind: "object";
  name: string;
  description: string;
  /** The `type` const of a message; absent for plain objects. */
  messageType?: string;
  /** Every property except the `type` discriminator, in schema order. */
  fields: Field[];
}

export interface EnumDef {
  kind: "enum";
  name: string;
  description: string;
  values: string[];
}

export interface UnionDef {
  kind: "union";
  name: string;
  description: string;
  /** Names of the message objects in the union, in schema order. */
  members: string[];
}

export type Def = ObjectDef | EnumDef | UnionDef;

export interface Model {
  title: string;
  description: string;
  version: number;
  defs: Def[];
}

export class SchemaError extends Error {
  override name = "SchemaError";
}

const typeNamePattern = /^[A-Z][A-Za-z0-9]*$/;
const fieldNamePattern = /^[a-z][A-Za-z0-9]*$/;
const messageTypePattern = /^[a-z][A-Za-z0-9]*(\.[a-z][A-Za-z0-9]*)*$/;

/** Names the generated files declare themselves or that shadow Swift types. */
const reservedTypeNames = new Set([
  "ToteProtocol",
  "ProtocolDecodeError",
  "Any",
  "Array",
  "Bool",
  "Codable",
  "CodingKeys",
  "Data",
  "Decoder",
  "Dictionary",
  "Encoder",
  "Equatable",
  "Error",
  "Int",
  "Optional",
  "Self",
  "Sendable",
  "String",
  "Type",
]);

/**
 * Swift keywords. A field may not use one (it would need backticks in every
 * initializer and assignment); an enum value may, and is escaped.
 */
export const swiftKeywords = new Set([
  "Any",
  "Self",
  "as",
  "associatedtype",
  "await",
  "break",
  "case",
  "catch",
  "class",
  "continue",
  "default",
  "defer",
  "deinit",
  "do",
  "else",
  "enum",
  "extension",
  "fallthrough",
  "false",
  "fileprivate",
  "for",
  "func",
  "guard",
  "if",
  "import",
  "in",
  "init",
  "inout",
  "internal",
  "is",
  "let",
  "nil",
  "open",
  "operator",
  "precedencegroup",
  "private",
  "protocol",
  "public",
  "repeat",
  "rethrows",
  "return",
  "self",
  "static",
  "struct",
  "subscript",
  "super",
  "switch",
  "throw",
  "throws",
  "true",
  "try",
  "typealias",
  "var",
  "where",
  "while",
]);

/** Field names the generated code uses for itself. */
const reservedFieldNames = new Set(["messageType", "type"]);

type JSONObject = Record<string, unknown>;

function isObject(value: unknown): value is JSONObject {
  return typeof value === "object" && value !== null && !Array.isArray(value);
}

function allowOnly(node: JSONObject, allowed: string[], where: string): void {
  for (const key of Object.keys(node)) {
    if (!allowed.includes(key)) {
      throw new SchemaError(
        `${where}: keyword "${key}" is not supported by protocol/codegen (allowed: ${allowed.join(", ")})`,
      );
    }
  }
}

function description(node: JSONObject, where: string): string {
  const text = node["description"];
  if (typeof text !== "string" || text.trim() === "") {
    throw new SchemaError(`${where}: needs a non-empty "description"`);
  }
  return text.trim();
}

function refName(ref: unknown, where: string): string {
  if (typeof ref !== "string" || !ref.startsWith("#/$defs/")) {
    throw new SchemaError(`${where}: "$ref" must look like "#/$defs/Name"`);
  }
  return ref.slice("#/$defs/".length);
}

function fieldType(node: JSONObject, where: string, allowDescription: boolean): FieldType {
  const extra = allowDescription ? ["description"] : [];
  if ("$ref" in node) {
    allowOnly(node, ["$ref", ...extra], where);
    return { kind: "ref", name: refName(node["$ref"], where) };
  }
  switch (node["type"]) {
    case "string": {
      // Only a field's own string may carry maxLength, not array items, so
      // the Swift emitter has one simple place to check it.
      allowOnly(node, ["type", ...extra, ...(allowDescription ? ["maxLength"] : [])], where);
      if (!("maxLength" in node)) return { kind: "string" };
      const maxLength = node["maxLength"];
      if (typeof maxLength !== "number" || !Number.isSafeInteger(maxLength) || maxLength < 1) {
        throw new SchemaError(`${where}: maxLength must be a whole number from 1`);
      }
      return { kind: "string", maxLength };
    }
    case "integer":
    case "boolean":
      allowOnly(node, ["type", ...extra], where);
      return { kind: node["type"] };
    case "array": {
      allowOnly(node, ["type", "items", ...extra], where);
      const items = node["items"];
      if (!isObject(items)) throw new SchemaError(`${where}: an array needs an "items" schema`);
      return { kind: "array", items: fieldType(items, `${where}.items`, false) };
    }
    default:
      throw new SchemaError(
        `${where}: type must be string, integer, boolean, array or a $ref (got ${JSON.stringify(node["type"])})`,
      );
  }
}

function readObject(name: string, node: JSONObject, where: string): ObjectDef {
  allowOnly(node, ["description", "type", "properties", "required"], where);
  const properties = node["properties"];
  if (!isObject(properties) || Object.keys(properties).length === 0) {
    throw new SchemaError(`${where}: an object needs at least one property`);
  }
  const requiredList = node["required"] ?? [];
  if (!Array.isArray(requiredList) || !requiredList.every((r) => typeof r === "string")) {
    throw new SchemaError(`${where}: "required" must be a list of property names`);
  }
  const required = new Set<string>(requiredList);
  if (required.size !== requiredList.length) {
    throw new SchemaError(`${where}: "required" lists a property twice`);
  }
  for (const key of required) {
    if (!(key in properties)) throw new SchemaError(`${where}: required property "${key}" is not defined`);
  }

  const def: ObjectDef = { kind: "object", name, description: description(node, where), fields: [] };
  for (const [key, value] of Object.entries(properties)) {
    const at = `${where}.properties.${key}`;
    if (!isObject(value)) throw new SchemaError(`${at}: must be a schema object`);
    if (key === "type") {
      const constant = value["const"];
      if (typeof constant !== "string" || !messageTypePattern.test(constant)) {
        throw new SchemaError(
          `${at}: the "type" property is the message discriminator and needs a "const" like "settings.get"`,
        );
      }
      allowOnly(value, ["const", "description"], at);
      if (!required.has("type")) throw new SchemaError(`${where}: "type" must be required`);
      def.messageType = constant;
      continue;
    }
    if (!fieldNamePattern.test(key)) {
      throw new SchemaError(`${at}: property names must be lowerCamelCase ASCII`);
    }
    if (swiftKeywords.has(key) || reservedFieldNames.has(key)) {
      throw new SchemaError(`${at}: "${key}" is a reserved name`);
    }
    def.fields.push({
      name: key,
      description: description(value, at),
      type: fieldType(value, at, true),
      required: required.has(key),
    });
  }
  return def;
}

function readEnum(name: string, node: JSONObject, where: string): EnumDef {
  allowOnly(node, ["description", "type", "enum"], where);
  const values = node["enum"];
  if (node["type"] !== "string" || !Array.isArray(values) || values.length === 0) {
    throw new SchemaError(`${where}: an enum must be "type": "string" with a non-empty "enum" list`);
  }
  for (const value of values) {
    if (typeof value !== "string" || !fieldNamePattern.test(value)) {
      throw new SchemaError(`${where}: enum values must be lowerCamelCase ASCII strings`);
    }
  }
  if (new Set(values).size !== values.length) throw new SchemaError(`${where}: enum lists a value twice`);
  return { kind: "enum", name, description: description(node, where), values: values as string[] };
}

function readUnion(name: string, node: JSONObject, where: string): UnionDef {
  allowOnly(node, ["description", "oneOf"], where);
  const oneOf = node["oneOf"];
  if (!Array.isArray(oneOf) || oneOf.length === 0) {
    throw new SchemaError(`${where}: "oneOf" must be a non-empty list`);
  }
  const members = oneOf.map((member, index) => {
    const at = `${where}.oneOf[${index}]`;
    if (!isObject(member)) throw new SchemaError(`${at}: must be {"$ref": ...}`);
    allowOnly(member, ["$ref"], at);
    return refName(member["$ref"], at);
  });
  return { kind: "union", name, description: description(node, where), members };
}

function checkRef(type: FieldType, defs: Map<string, Def>, where: string): void {
  if (type.kind === "array") return checkRef(type.items, defs, where);
  if (type.kind !== "ref") return;
  const target = defs.get(type.name);
  if (!target) throw new SchemaError(`${where}: "$ref" to unknown def "${type.name}"`);
  if (target.kind === "union") {
    throw new SchemaError(`${where}: a field may not refer to the message union "${type.name}"`);
  }
}

/** Validates the schema and returns the model, or throws a SchemaError. */
export function readModel(schema: unknown): Model {
  if (!isObject(schema)) throw new SchemaError("schema: must be a JSON object");
  allowOnly(schema, ["$schema", "$id", "title", "description", "x-protocol-version", "$defs"], "schema");
  const title = schema["title"];
  if (typeof title !== "string" || title.trim() === "") throw new SchemaError('schema: needs a "title"');
  const version = schema["x-protocol-version"];
  if (typeof version !== "number" || !Number.isSafeInteger(version) || version < 1) {
    throw new SchemaError('schema: "x-protocol-version" must be a whole number from 1');
  }
  const rawDefs = schema["$defs"];
  if (!isObject(rawDefs)) throw new SchemaError('schema: needs "$defs"');

  const defs = new Map<string, Def>();
  for (const [name, node] of Object.entries(rawDefs)) {
    const where = `$defs.${name}`;
    if (!typeNamePattern.test(name)) throw new SchemaError(`${where}: def names must be UpperCamelCase ASCII`);
    if (reservedTypeNames.has(name)) throw new SchemaError(`${where}: "${name}" is a reserved name`);
    if (!isObject(node)) throw new SchemaError(`${where}: must be a schema object`);
    if ("oneOf" in node) defs.set(name, readUnion(name, node, where));
    else if ("enum" in node) defs.set(name, readEnum(name, node, where));
    else if (node["type"] === "object") defs.set(name, readObject(name, node, where));
    else throw new SchemaError(`${where}: must be an object, a string enum or a oneOf union`);
  }

  const inUnion = new Set<string>();
  for (const def of defs.values()) {
    if (def.kind === "object") {
      for (const field of def.fields) checkRef(field.type, defs, `$defs.${def.name}.properties.${field.name}`);
    }
    if (def.kind !== "union") continue;
    const seen = new Set<string>();
    for (const member of def.members) {
      const target = defs.get(member);
      const where = `$defs.${def.name}`;
      if (target?.kind !== "object" || target.messageType === undefined) {
        throw new SchemaError(`${where}: member "${member}" must be an object with a "type" const`);
      }
      if (seen.has(target.messageType)) {
        throw new SchemaError(`${where}: message type "${target.messageType}" appears twice`);
      }
      seen.add(target.messageType);
      inUnion.add(member);
    }
  }
  for (const def of defs.values()) {
    if (def.kind === "object" && def.messageType !== undefined && !inUnion.has(def.name)) {
      throw new SchemaError(`$defs.${def.name}: a message must be listed in a oneOf union`);
    }
  }

  return {
    title: title.trim(),
    description: description(schema, "schema"),
    version,
    defs: [...defs.values()],
  };
}

/** "settings.get" -> "settingsGet": the Swift case name of a message type. */
export function caseName(messageType: string): string {
  return messageType
    .split(".")
    .map((part, index) => (index === 0 ? part : part[0]!.toUpperCase() + part.slice(1)))
    .join("");
}

/** The doc comment of the version constant in both languages. */
export const versionDoc =
  "The protocol version (`x-protocol-version` in the schema). The helper sends it in `hello`; the host stops a helper whose version differs. Adding a message type, an enum value or a required field is a breaking change and bumps it, because both decoders refuse what they do not know.";

/** Splits prose into lines of at most `width` characters. */
export function wrap(text: string, width: number): string[] {
  const lines: string[] = [];
  let line = "";
  for (const word of text.split(/\s+/).filter(Boolean)) {
    if (line !== "" && line.length + 1 + word.length > width) {
      lines.push(line);
      line = word;
    } else {
      line = line === "" ? word : `${line} ${word}`;
    }
  }
  if (line !== "") lines.push(line);
  return lines;
}
