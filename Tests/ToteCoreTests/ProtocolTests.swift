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
  case host(ToteProtocol.HostMessage)
  case helper(ToteProtocol.HelperMessage)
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
    case "host": return .host(try decoder.decode(ToteProtocol.HostMessage.self, from: message))
    case "helper":
      return .helper(try decoder.decode(ToteProtocol.HelperMessage.self, from: message))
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
  "hello": .helper(.hello(ToteProtocol.HelloMessage(protocolVersion: 1, toteVersion: "0.0.0"))),
  "status": .helper(
    .status(
      ToteProtocol.StatusMessage(
        status: ToteProtocol.Status(
          clipCount: 42,
          permissions: ToteProtocol.Permissions(
            accessibility: .granted, screenRecording: .notGranted)
        )
      )
    )
  ),
  "status with paste and shortcut state": .helper(
    .status(
      ToteProtocol.StatusMessage(
        status: ToteProtocol.Status(
          needsAccessibility: true,
          shortcuts: ToteProtocol.ShortcutsStatus(openNotch: .on, pasteRecent: .clash),
          clipCount: 3,
          permissions: ToteProtocol.Permissions(
            accessibility: .notGranted, screenRecording: .notGranted)
        )
      )
    )
  ),
  "settings.set with shortcuts": .host(
    .settingsSet(
      ToteProtocol.SettingsSetMessage(
        id: "r6",
        settings: ToteProtocol.Settings(
          paused: false, retention: .days30, ignoredApps: [], skippedTypes: [],
          clickAction: .paste, screens: [],
          shortcuts: ToteProtocol.Shortcuts(
            openNotch: ToteProtocol.Hotkey(key: .v, modifiers: [.control, .command]),
            pasteRecent: ToteProtocol.DigitHotkeys(modifiers: [.control, .option, .shift])))
      )
    )
  ),
  "settings.set with every shortcut off": .host(
    .settingsSet(
      ToteProtocol.SettingsSetMessage(
        id: "r7",
        settings: ToteProtocol.Settings(
          paused: false, retention: .days30, ignoredApps: [], skippedTypes: [],
          clickAction: .copy, screens: [], shortcuts: ToteProtocol.Shortcuts())
      )
    )
  ),
  "settings.get": .host(.settingsGet(ToteProtocol.SettingsGetMessage(id: "r1"))),
  "settings.set": .host(
    .settingsSet(
      ToteProtocol.SettingsSetMessage(
        id: "r2",
        settings: ToteProtocol.Settings(
          paused: false,
          retention: .days30,
          maxItemSizeMB: 250,
          ignoredApps: ["com.agilebits.onepassword7", "com.apple.keychainaccess"],
          skippedTypes: ["com.example.secret"],
          clickAction: .paste,
          screens: [
            ToteProtocol.ScreenSetting(
              screenId: "37D8832A-2D66-02CA-B9F7-8F30A301B230", mode: .off),
            ToteProtocol.ScreenSetting(
              screenId: "0E6F2B9C-41A1-4C2B-9E55-1D7C3A0F8B11", mode: .pill),
          ],
          screenshotHistory: true
        )
      )
    )
  ),
  "settings.set without a size limit": .host(
    .settingsSet(
      ToteProtocol.SettingsSetMessage(
        id: "r3",
        settings: ToteProtocol.Settings(
          paused: true, retention: .forever, ignoredApps: [], skippedTypes: [], clickAction: .copy,
          screens: [])
      )
    )
  ),
  "settings.set with a null size limit": .host(
    .settingsSet(
      ToteProtocol.SettingsSetMessage(
        id: "r4",
        settings: ToteProtocol.Settings(
          paused: true, retention: .days7, ignoredApps: [], skippedTypes: [], clickAction: .copy,
          screens: [])
      )
    )
  ),
  "settings.set with an unknown field": .host(
    .settingsSet(
      ToteProtocol.SettingsSetMessage(
        id: "r5",
        settings: ToteProtocol.Settings(
          paused: false, retention: .days90, ignoredApps: [], skippedTypes: [],
          clickAction: .paste, screens: [])
      )
    )
  ),
  "settings": .helper(
    .settings(
      ToteProtocol.SettingsMessage(
        replyTo: "r1",
        settings: ToteProtocol.Settings(
          paused: false, retention: .days15, maxItemSizeMB: 1, ignoredApps: [],
          skippedTypes: [], clickAction: .paste, screens: [])
      )
    )
  ),
  "defaultCategories.set": .host(
    .defaultCategoriesSet(
      ToteProtocol.DefaultCategoriesSetMessage(
        id: "r12",
        categories: [
          ToteProtocol.DefaultCategory(id: "prompts", name: "Prompts", color: .purple),
          ToteProtocol.DefaultCategory(id: "snippets", name: "Snippets", color: .teal),
        ])
    )
  ),
  "defaultCategories.set with no categories": .host(
    .defaultCategoriesSet(ToteProtocol.DefaultCategoriesSetMessage(id: "r13", categories: []))
  ),
  "defaultCategories": .helper(
    .defaultCategories(
      ToteProtocol.DefaultCategoriesMessage(replyTo: "r12", added: ["snippets"]))
  ),
  "event.action": .helper(
    .eventAction(
      ToteProtocol.ActionEventMessage(
        actionId: "send-to-chat",
        clip: ToteProtocol.Clip(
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
      ToteProtocol.ActionEventMessage(
        actionId: "quick-note",
        clip: ToteProtocol.Clip(
          id: "c8",
          kind: .text,
          text: "naïve café \"quoted\" line one\nline two 東京 🧳 / \\",
          paths: [],
          tags: [.error, .stackTrace]
        )
      )
    )
  ),
  "event.action with text at the limit": .helper(
    .eventAction(
      ToteProtocol.ActionEventMessage(
        actionId: "quick-note",
        clip: ToteProtocol.Clip(
          id: "c9", kind: .text, text: String(repeating: "a", count: 16382) + "🧳", paths: [])
      )
    )
  ),
  "event.error": .helper(
    .eventError(
      ToteProtocol.ErrorEventMessage(
        code: .badSettings,
        message: "maxItemSizeMB must be from 1 to 250",
        replyTo: "r2"
      )
    )
  ),
  "event.error without a request": .helper(
    .eventError(ToteProtocol.ErrorEventMessage(code: .internal, message: "store unavailable"))
  ),
  "status with pasteboard access": .helper(
    .status(
      ToteProtocol.StatusMessage(
        status: ToteProtocol.Status(
          clipCount: 0,
          permissions: ToteProtocol.Permissions(
            accessibility: .notGranted, screenRecording: .notGranted),
          pasteboardAccess: ToteProtocol.PasteboardAccess(state: .needsAccess, copiesNotSaved: 3)
        )
      )
    )
  ),
  "status with screenshot access denied": .helper(
    .status(
      ToteProtocol.StatusMessage(
        status: ToteProtocol.Status(
          clipCount: 0,
          permissions: ToteProtocol.Permissions(
            accessibility: .notGranted, screenRecording: .notGranted),
          screenshotAccess: ToteProtocol.ScreenshotAccess(
            state: .denied, folder: "/Users/me/Desktop")
        )
      )
    )
  ),
  "status with screenshot history off": .helper(
    .status(
      ToteProtocol.StatusMessage(
        status: ToteProtocol.Status(
          clipCount: 2,
          permissions: ToteProtocol.Permissions(accessibility: .granted, screenRecording: .granted),
          screenshotAccess: ToteProtocol.ScreenshotAccess(state: .notNeeded)
        )
      )
    )
  ),
  "pasteboard.requestAccess": .host(
    .pasteboardRequestAccess(ToteProtocol.PasteboardRequestAccessMessage(id: "r6"))
  ),
  "pasteboard.access": .helper(
    .pasteboardAccess(
      ToteProtocol.PasteboardAccessMessage(
        replyTo: "r6", result: .asked,
        pasteboardAccess: ToteProtocol.PasteboardAccess(state: .denied, copiesNotSaved: 0))
    )
  ),
  "actions.set": .host(
    .actionsSet(
      ToteProtocol.ActionsSetMessage(
        id: "r8",
        actions: [
          ToteProtocol.HostAction(id: "send-to-chat", label: "Send to chat", types: [.any]),
          ToteProtocol.HostAction(id: "quick-note", label: "Quick note", types: [.text, .image]),
        ])
    )
  ),
  "actions.set with no actions": .host(
    .actionsSet(ToteProtocol.ActionsSetMessage(id: "r9", actions: []))
  ),
  "actions.set with card buttons": .host(
    .actionsSet(
      ToteProtocol.ActionsSetMessage(
        id: "r12",
        actions: [
          ToteProtocol.HostAction(
            id: "send-to-chat", label: "Send to chat", types: [.any], symbol: "bubble.left",
            cardButton: true),
          ToteProtocol.HostAction(
            id: "attach", label: "Attach", types: [.image], symbol: "paperclip", cardButton: false),
          ToteProtocol.HostAction(
            id: "quick-note", label: "Quick note", types: [.text], cardButton: true),
        ])
    )
  ),
  "actions with a card button": .helper(
    .actions(
      ToteProtocol.ActionsMessage(
        replyTo: "r12",
        actions: [
          ToteProtocol.HostAction(
            id: "send-to-chat", label: "Send to chat", types: [.any], symbol: "bubble.left",
            cardButton: true)
        ])
    )
  ),
  "actions": .helper(
    .actions(
      ToteProtocol.ActionsMessage(
        replyTo: "r8",
        actions: [
          ToteProtocol.HostAction(id: "quick-note", label: "Quick note", types: [.text, .image])
        ])
    )
  ),
  "settings.set with a theme": .host(
    .settingsSet(
      ToteProtocol.SettingsSetMessage(
        id: "r10",
        settings: ToteProtocol.Settings(
          paused: false, retention: .days30, ignoredApps: [], skippedTypes: [],
          clickAction: .paste, screens: [],
          theme: ToteProtocol.Theme(accent: "#2a9d8f", fontFamily: "Avenir Next", cornerRadius: 8))
      )
    )
  ),
  "settings.set with an empty theme": .host(
    .settingsSet(
      ToteProtocol.SettingsSetMessage(
        id: "r11",
        settings: ToteProtocol.Settings(
          paused: false, retention: .days30, ignoredApps: [], skippedTypes: [],
          clickAction: .paste, screens: [], theme: ToteProtocol.Theme())
      )
    )
  ),
  "settings.set with the secret checks off": .host(
    .settingsSet(
      ToteProtocol.SettingsSetMessage(
        id: "r30",
        settings: ToteProtocol.Settings(
          paused: false, retention: .days30, ignoredApps: [], skippedTypes: [], skipSecrets: false,
          clickAction: .paste, screens: [])
      )
    )
  ),
  "event.action with files": .helper(
    .eventAction(
      ToteProtocol.ActionEventMessage(
        actionId: "send-to-chat",
        clip: ToteProtocol.Clip(
          id: "12", kind: .file, text: "Report.pdf",
          paths: ["/Users/example/Report.pdf", "/Users/example/Notes.txt"],
          sourceApp: "com.apple.finder"))
    )
  ),
  "history.clear": .host(.historyClear(ToteProtocol.HistoryClearMessage(id: "r9"))),
  "history.cleared": .helper(
    .historyCleared(ToteProtocol.HistoryClearedMessage(replyTo: "r9", deleted: 42))),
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
      try JSONDecoder().decode(ToteProtocol.SettingsGetMessage.self, from: line)
    }
  }

  /// The helper must cut long text before it sends a clip (AGENTS.md rule
  /// 4), so encoding a longer one is a bug that must not reach the host.
  @Test func encodingRefusesClipTextOverTheLimit() {
    let clip = ToteProtocol.Clip(
      id: "c1", kind: .text, text: String(repeating: "a", count: 16385), paths: [])
    #expect(throws: EncodingError.self) { try JSONEncoder().encode(clip) }
  }

  @Test func messageTypeNamesMatchTheWire() {
    #expect(ToteProtocol.HelloMessage.messageType == "hello")
    #expect(ToteProtocol.SettingsGetMessage.messageType == "settings.get")
    #expect(ToteProtocol.ActionEventMessage.messageType == "event.action")
    #expect(
      ToteProtocol.PasteboardRequestAccessMessage.messageType == "pasteboard.requestAccess")
    #expect(ToteProtocol.PasteboardAccessMessage.messageType == "pasteboard.access")
    #expect(ToteProtocol.ActionsSetMessage.messageType == "actions.set")
    #expect(ToteProtocol.ActionsMessage.messageType == "actions")
    #expect(ToteProtocol.DefaultCategoriesSetMessage.messageType == "defaultCategories.set")
    #expect(ToteProtocol.DefaultCategoriesMessage.messageType == "defaultCategories")
  }
}
