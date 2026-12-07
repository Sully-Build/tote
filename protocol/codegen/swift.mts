// Emits the Swift Codable types for the protocol. The text is run through
// `swift format` afterwards (see generate.mts), so this file only has to emit
// valid Swift; the gate's `swift format lint --strict` then holds for it.
//
// Plain objects use synthesized Codable: optional fields decode `null` or a
// missing key as nil and encode nil by leaving the key out, and unknown keys
// are ignored. The TypeScript decoders follow the same three rules, so both
// sides accept and produce the same JSON.

import { type Def, type EnumDef, type FieldType, type Model, type ObjectDef, type UnionDef, caseName, swiftKeywords, wrap } from "./model.mts";

const docWidth = 76;

function doc(text: string, indent: string): string[] {
  return wrap(text, docWidth - indent.length).map((line) => `${indent}/// ${line}`);
}

function swiftType(type: FieldType): string {
  switch (type.kind) {
    case "string":
      return "String";
    case "integer":
      return "Int";
    case "boolean":
      return "Bool";
    case "ref":
      return type.name;
    case "array":
      return `[${swiftType(type.items)}]`;
  }
}

function escapeCase(name: string): string {
  return swiftKeywords.has(name) ? `\`${name}\`` : name;
}

function quote(text: string): string {
  return JSON.stringify(text);
}

const conformances = "Codable, Equatable, Sendable";

function initializer(def: ObjectDef): string[] {
  const params = def.fields.map(
    (f) => `${f.name}: ${swiftType(f.type)}${f.required ? "" : "? = nil"}`,
  );
  return [
    `  /// Creates a \`${def.name}\` from its fields.`,
    `  public init(${params.join(", ")}) {`,
    ...def.fields.map((f) => `    self.${f.name} = ${f.name}`),
    "  }",
  ];
}

function properties(def: ObjectDef): string[] {
  return def.fields.flatMap((f) => [
    ...doc(f.description, "  "),
    `  public var ${f.name}: ${swiftType(f.type)}${f.required ? "" : "?"}`,
    "",
  ]);
}

function plainObject(def: ObjectDef): string[] {
  return [
    ...doc(def.description, ""),
    `public struct ${def.name}: ${conformances} {`,
    ...properties(def),
    ...initializer(def),
    "}",
  ];
}

/**
 * A message struct writes and checks its own `type` key, so a struct decoded
 * on its own (not through its union) still refuses a line of another type.
 */
function messageObject(def: ObjectDef): string[] {
  const type = def.messageType!;
  const decodeLines = def.fields.map((f) =>
    f.required
      ? `    self.${f.name} = try container.decode(${swiftType(f.type)}.self, forKey: .${f.name})`
      : `    self.${f.name} = try container.decodeIfPresent(${swiftType(f.type)}.self, forKey: .${f.name})`,
  );
  const encodeLines = def.fields.map((f) =>
    f.required
      ? `    try container.encode(${f.name}, forKey: .${f.name})`
      : `    try container.encodeIfPresent(${f.name}, forKey: .${f.name})`,
  );
  return [
    ...doc(def.description, ""),
    `public struct ${def.name}: ${conformances} {`,
    "  /// The value of this message's `type` key on the wire.",
    `  public static let messageType = ${quote(type)}`,
    "",
    ...properties(def),
    ...initializer(def),
    "",
    "  private enum CodingKeys: String, CodingKey {",
    "    case type",
    ...def.fields.map((f) => `    case ${f.name}`),
    "  }",
    "",
    "  public init(from decoder: any Decoder) throws {",
    "    let container = try decoder.container(keyedBy: CodingKeys.self)",
    "    let type = try container.decode(String.self, forKey: .type)",
    "    guard type == Self.messageType else {",
    "      throw DecodingError.dataCorruptedError(",
    `        forKey: .type, in: container, debugDescription: "expected type ${type.replaceAll('"', '\\"')}")`,
    "    }",
    ...decodeLines,
    "  }",
    "",
    "  public func encode(to encoder: any Encoder) throws {",
    "    var container = encoder.container(keyedBy: CodingKeys.self)",
    "    try container.encode(Self.messageType, forKey: .type)",
    ...encodeLines,
    "  }",
    "}",
  ];
}

function enumeration(def: EnumDef): string[] {
  return [
    ...doc(def.description, ""),
    `public enum ${def.name}: String, CaseIterable, ${conformances} {`,
    ...def.values.map((value) => `  case ${escapeCase(value)}`),
    "}",
  ];
}

/**
 * The error for an unknown type does not repeat the type string: decode
 * errors reach logs, and a garbage line may hold anything (AGENTS.md rule 7).
 */
function union(def: UnionDef, objects: Map<string, ObjectDef>): string[] {
  const members = def.members.map((name) => {
    const object = objects.get(name)!;
    return { name, case: caseName(object.messageType!) };
  });
  return [
    ...doc(def.description, ""),
    `public enum ${def.name}: ${conformances} {`,
    ...members.map((m) => `  case ${m.case}(${m.name})`),
    "",
    "  private enum CodingKeys: String, CodingKey {",
    "    case type",
    "  }",
    "",
    "  public init(from decoder: any Decoder) throws {",
    "    let container = try decoder.container(keyedBy: CodingKeys.self)",
    "    switch try container.decode(String.self, forKey: .type) {",
    ...members.flatMap((m) => [
      `    case ${m.name}.messageType:`,
      `      self = .${m.case}(try ${m.name}(from: decoder))`,
    ]),
    "    default:",
    "      throw DecodingError.dataCorruptedError(",
    `        forKey: .type, in: container, debugDescription: "unknown ${def.name} type")`,
    "    }",
    "  }",
    "",
    "  public func encode(to encoder: any Encoder) throws {",
    "    switch self {",
    ...members.flatMap((m) => [`    case .${m.case}(let message):`, "      try message.encode(to: encoder)"]),
    "    }",
    "  }",
    "}",
  ];
}

function definition(def: Def, objects: Map<string, ObjectDef>): string[] {
  switch (def.kind) {
    case "object":
      return def.messageType === undefined ? plainObject(def) : messageObject(def);
    case "enum":
      return enumeration(def);
    case "union":
      return union(def, objects);
  }
}

/** Swift source before `swift format`. */
export function swiftSource(model: Model, schemaPath: string): string {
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
      "/// Constants of the stdio protocol.",
      "public enum ToteProtocol {",
      ...doc(
        "The protocol version (`x-protocol-version` in the schema). The helper sends it in `hello`; the host stops a helper whose version differs. Bump it on every change that an older peer cannot read.",
        "  ",
      ),
      `  public static let version = ${model.version}`,
      "}",
    ],
    ...model.defs.map((def) => definition(def, objects)),
  ];
  return blocks.map((block) => block.join("\n")).join("\n\n") + "\n";
}
