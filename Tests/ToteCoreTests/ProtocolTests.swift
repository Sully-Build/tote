import Foundation
import Testing

@testable import ToteCore

// Round-trip proof for the protocol (BUILD_PLAN.md, S1). The fixtures in
// protocol/fixtures are shared with npm/test/protocol.test.ts. Both languages
// decode every fixture to the same value they build by hand, and encode that
// value back to the same JSON. So a line the npm client writes decodes here,
// and a line the helper writes decodes in TypeScript. If a generator change
// makes the two sides disagree, one of the two tests fails.

/// A message of either direction, so one table can hold both.
enum AnyMessage: Equatable, Sendable {
  case host(HostMessage)
  case helper(HelperMessage)
}

struct ProtocolFixture: Sendable, CustomTestStringConvertible {
  let name: String
  let direction: String
  let message: Data
  let encodesAs: Data?

  var testDescription: String { name }

  /// Decodes the fixture with the generated Codable types.
  func decode() throws -> AnyMessage {
    let decoder = JSONDecoder()
    switch direction {
    case "host": return .host(try decoder.decode(HostMessage.self, from: message))
    case "helper": return .helper(try decoder.decode(HelperMessage.self, from: message))
    default: throw CocoaError(.coderInvalidValue)
    }
  }
}

enum ProtocolFixtures {
  static let directory = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .appendingPathComponent("protocol")

  static let valid = load("fixtures/valid.json")
  static let invalid = load("fixtures/invalid.json")

  /// Returns an empty list when the file is missing or malformed; the
  /// `fixturesLoad` test then fails with the reason.
  static func load(_ path: String) -> [ProtocolFixture] {
    (try? loadOrThrow(path)) ?? []
  }

  static func loadOrThrow(_ path: String) throws -> [ProtocolFixture] {
    let data = try Data(contentsOf: directory.appendingPathComponent(path))
    let items = try #require(try JSONSerialization.jsonObject(with: data) as? [[String: Any]])
    return try items.map { item in
      ProtocolFixture(
        name: try #require(item["name"] as? String),
        direction: try #require(item["direction"] as? String),
        message: try json(try #require(item["message"])),
        encodesAs: try item["encodesAs"].map(json)
      )
    }
  }

  static func json(_ object: Any) throws -> Data {
    try JSONSerialization.data(withJSONObject: object, options: [.fragmentsAllowed])
  }

  /// JSON text with sorted keys, so key order never fails a test.
  static func canonical(_ data: Data) throws -> String {
    let object = try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
    let sorted = try JSONSerialization.data(
      withJSONObject: object,
      options: [.sortedKeys, .withoutEscapingSlashes, .fragmentsAllowed]
    )
    return String(decoding: sorted, as: UTF8.self)
  }
}

/// The value each valid fixture must decode to. Kept in step with
/// `hostExpected` and `helperExpected` in npm/test/protocol.test.ts.
let expectedMessages: [String: AnyMessage] = [
  "hello": .helper(.hello(HelloMessage(protocolVersion: 1, toteVersion: "0.0.0"))),
  "status": .helper(
    .status(
      StatusMessage(
        status: Status(
          clipCount: 42,
          permissions: Permissions(accessibility: .granted, screenRecording: .notGranted)
        )
      )
    )
  ),
  "settings.get": .host(.settingsGet(SettingsGetMessage(id: "r1"))),
  "settings.set": .host(
    .settingsSet(
      SettingsSetMessage(
        id: "r2",
        settings: Settings(
          paused: false,
          retention: .days30,
          maxItemSizeMB: 250,
          ignoredApps: ["com.agilebits.onepassword7", "com.apple.keychainaccess"],
          skippedTypes: ["com.example.secret"],
          clickAction: .paste,
          screens: [
            ScreenSetting(screenId: "37D8832A-2D66-02CA-B9F7-8F30A301B230", mode: .off),
            ScreenSetting(screenId: "0E6F2B9C-41A1-4C2B-9E55-1D7C3A0F8B11", mode: .pill),
          ]
        )
      )
    )
  ),
  "settings.set without a size limit": .host(
    .settingsSet(
      SettingsSetMessage(
        id: "r3",
        settings: Settings(
          paused: true, retention: .forever, ignoredApps: [], skippedTypes: [], clickAction: .copy,
          screens: [])
      )
    )
  ),
  "settings.set with a null size limit": .host(
    .settingsSet(
      SettingsSetMessage(
        id: "r4",
        settings: Settings(
          paused: true, retention: .days7, ignoredApps: [], skippedTypes: [], clickAction: .copy,
          screens: [])
      )
    )
  ),
  "settings.set with an unknown field": .host(
    .settingsSet(
      SettingsSetMessage(
        id: "r5",
        settings: Settings(
          paused: false, retention: .days90, ignoredApps: [], skippedTypes: [],
          clickAction: .paste, screens: [])
      )
    )
  ),
  "settings": .helper(
    .settings(
      SettingsMessage(
        replyTo: "r1",
        settings: Settings(
          paused: false, retention: .days15, maxItemSizeMB: 1, ignoredApps: [],
          skippedTypes: [], clickAction: .paste, screens: [])
      )
    )
  ),
  "event.action": .helper(
    .eventAction(
      ActionEventMessage(
        actionId: "send-to-chat",
        clip: Clip(
          id: "c7",
          kind: .image,
          paths: ["/Users/me/Library/Application Support/Sully/tote/blobs/ab12.png"],
          sourceApp: "com.apple.Safari"
        )
      )
    )
  ),
  "event.action with text": .helper(
    .eventAction(
      ActionEventMessage(
        actionId: "quick-note",
        clip: Clip(
          id: "c8",
          kind: .text,
          text: "naïve café \"quoted\" line one\nline two 東京 🧳 / \\",
          paths: []
        )
      )
    )
  ),
  "event.error": .helper(
    .eventError(
      ErrorEventMessage(
        code: .badSettings,
        message: "maxItemSizeMB must be from 1 to 250",
        replyTo: "r2"
      )
    )
  ),
  "event.error without a request": .helper(
    .eventError(ErrorEventMessage(code: .internal, message: "store unavailable"))
  ),
]

@Suite struct ProtocolTests {
  @Test func fixturesLoad() throws {
    #expect(try !ProtocolFixtures.loadOrThrow("fixtures/valid.json").isEmpty)
    #expect(try !ProtocolFixtures.loadOrThrow("fixtures/invalid.json").isEmpty)
  }

  @Test func protocolVersionMatchesTheSchema() throws {
    let data = try Data(
      contentsOf: ProtocolFixtures.directory.appendingPathComponent("tote.schema.json"))
    let schema = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
    #expect(schema["x-protocol-version"] as? Int == ToteProtocol.version)
  }

  @Test func everyValidFixtureHasAnExpectedValue() {
    let names = Set(ProtocolFixtures.valid.map(\.name))
    #expect(names == Set(expectedMessages.keys))
  }

  @Test(arguments: ProtocolFixtures.valid)
  func validFixtureDecodesToTheExpectedValue(_ fixture: ProtocolFixture) throws {
    let expected = try #require(expectedMessages[fixture.name])
    #expect(try fixture.decode() == expected)
  }

  @Test(arguments: ProtocolFixtures.valid)
  func validFixtureEncodesBackToTheFixture(_ fixture: ProtocolFixture) throws {
    let expected = try #require(expectedMessages[fixture.name])
    let encoder = JSONEncoder()
    let line: Data
    switch expected {
    case .host(let message): line = try encoder.encode(message)
    case .helper(let message): line = try encoder.encode(message)
    }
    #expect(!line.contains(UInt8(ascii: "\n")), "a message must fit on one line")
    #expect(
      try ProtocolFixtures.canonical(line)
        == ProtocolFixtures.canonical(fixture.encodesAs ?? fixture.message))
  }

  @Test(arguments: ProtocolFixtures.invalid)
  func invalidFixtureIsRejected(_ fixture: ProtocolFixture) {
    #expect(throws: (any Error).self) { try fixture.decode() }
  }

  /// A message struct decoded on its own, not through its union, must still
  /// refuse a line of another type.
  @Test func messageStructRefusesAnotherType() {
    let line = Data(#"{"type":"settings.set","id":"r1"}"#.utf8)
    #expect(throws: DecodingError.self) {
      try JSONDecoder().decode(SettingsGetMessage.self, from: line)
    }
  }

  @Test func messageTypeNamesMatchTheWire() {
    #expect(HelloMessage.messageType == "hello")
    #expect(SettingsGetMessage.messageType == "settings.get")
    #expect(ActionEventMessage.messageType == "event.action")
  }
}
