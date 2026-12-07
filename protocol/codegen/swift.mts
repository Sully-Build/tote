// Emits the Swift Codable types for the protocol. The text is run through
// `swift format` afterwards (see generate.mts), so this file only has to emit
// valid Swift; the gate's `swift format lint --strict` then holds for it.
//
// Every generated type is nested in `enum ToteProtocol` (ToteProtocol.Clip,
// ToteProtocol.Settings, ...). ToteCore's own models (the stored clip, the
// rules) live in the same module, and wire types must not take their names:
// a wire type changes only with a protocol version, a domain model whenever
// the logic needs it. The helper maps one to the other at the edge.

import { type Def, type EnumDef, type FieldType, type Model, type ObjectDef, type UnionDef, caseName, swiftKeywords, versionDoc, wrap } from "./model.mts";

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

/** 16384 -> "16_384", the form swift-format's GroupNumericLiterals wants. */
function swiftInteger(value: number): string {
  return String(value).replace(/\B(?=(\d{3})+$)/g, "_");
}

/** Fields with a maxLength, and the Swift expression for their length. */
function lengthChecks(def: ObjectDef, prefix: string): { name: string; max: number; length: string }[] {
  return def.fields.flatMap((f) =>
    f.type.kind === "string" && f.type.maxLength !== undefined
      ? [
          {
            name: f.name,
            max: f.type.maxLength,
            length: f.required ? `${prefix}${f.name}.utf16.count` : `(${prefix}${f.name}?.utf16.count ?? 0)`,
          },
        ]
      : [],
  );
}

/**
 * Every struct has hand-made Codable (not synthesized) so it can check what
 * synthesized code cannot:
 * - a message writes and checks its own `type` key, so a struct decoded on
 *   its own (not through its union) still refuses a line of another type;
 * - a string with maxLength is checked in UTF-16 code units, the unit
 *   JavaScript's `length` counts, so both sides draw the line at the same
 *   place. Encoding checks it too: sending longer text is a helper bug that
 *   must not reach the host. The error carries the length, never the text.
 * Optional fields decode `null` or a missing key as nil and encode nil by
 * leaving the key out; unknown keys are ignored. The TypeScript decoders
 * follow the same rules.
 */
function struct(def: ObjectDef): string[] {
  const type = def.messageType;
  const keys = [...(type === undefined ? [] : ["type"]), ...def.fields.map((f) => f.name)];
  const decodeLines = def.fields.map((f) =>
    f.required
      ? `    self.${f.name} = try container.decode(${swiftType(f.type)}.self, forKey: .${f.name})`
      : `    self.${f.name} = try container.decodeIfPresent(${swiftType(f.type)}.self, forKey: .${f.name})`,
  );
  const decodeChecks = lengthChecks(def, "self.").flatMap((c) => [
    `    guard ${c.length} <= ${swiftInteger(c.max)} else {`,
    "      throw DecodingError.dataCorruptedError(",
    `        forKey: .${c.name}, in: container, debugDescription: "longer than ${c.max} UTF-16 code units")`,
    "    }",
  ]);
  const encodeChecks = lengthChecks(def, "").flatMap((c) => [
    `    guard ${c.length} <= ${swiftInteger(c.max)} else {`,
    "      throw EncodingError.invalidValue(",
    `        ${c.length},`,
    "        EncodingError.Context(",
    `          codingPath: encoder.codingPath + [CodingKeys.${c.name}],`,
    `          debugDescription: "longer than ${c.max} UTF-16 code units"))`,
    "    }",
  ]);
  const encodeLines = def.fields.map((f) =>
    f.required
      ? `    try container.encode(${f.name}, forKey: .${f.name})`
      : `    try container.encodeIfPresent(${f.name}, forKey: .${f.name})`,
  );
  return [
    ...doc(def.description, ""),
    `public struct ${def.name}: ${conformances} {`,
    ...(type === undefined
      ? []
      : ["  /// The value of this message's `type` key on the wire.", `  public static let messageType = ${quote(type)}`, ""]),
    ...properties(def),
    ...initializer(def),
    "",
    "  private enum CodingKeys: String, CodingKey {",
    ...keys.map((key) => `    case ${key}`),
    "  }",
    "",
    "  public init(from decoder: any Decoder) throws {",
    "    let container = try decoder.container(keyedBy: CodingKeys.self)",
    ...(type === undefined
      ? []
      : [
          "    let type = try container.decode(String.self, forKey: .type)",
          "    guard type == Self.messageType else {",
          "      throw DecodingError.dataCorruptedError(",
          `        forKey: .type, in: container, debugDescription: "expected type ${type}")`,
          "    }",
        ]),
    ...decodeLines,
    ...decodeChecks,
    "  }",
    "",
    "  public func encode(to encoder: any Encoder) throws {",
    ...encodeChecks,
    "    var container = encoder.container(keyedBy: CodingKeys.self)",
    ...(type === undefined ? [] : ["    try container.encode(Self.messageType, forKey: .type)"]),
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
      return struct(def);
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
      "/// The stdio protocol: its version and every message type, as generated",
      "/// from the schema.",
      "public enum ToteProtocol {",
      ...doc(versionDoc, "  "),
      `  public static let version = ${model.version}`,
      "}",
    ],
    ["extension ToteProtocol {", model.defs.map((def) => definition(def, objects).join("\n")).join("\n\n"), "}"],
  ];
  return blocks.map((block) => block.join("\n")).join("\n\n") + "\n";
}
