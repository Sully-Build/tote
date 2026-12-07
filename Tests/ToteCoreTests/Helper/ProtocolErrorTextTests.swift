import Foundation
import Testing

@testable import ToteCore

/// AGENTS.md rule 7: clipboard content never goes to logs. A host line that
/// fails to decode is answered with an `event.error` whose text the host
/// logs, and Foundation's `DecodingError` text can repeat the bad value
/// (for example an unknown enum raw value). These tests mirror the TS test
/// "a decode error never echoes the bad value".
@Suite struct ProtocolErrorTextTests {
  static let secret = "SECRET-CLIP-4242"

  func decodeError(_ json: String) throws -> any Error {
    do {
      _ = try JSONDecoder().decode(ToteProtocol.HostMessage.self, from: Data(json.utf8))
    } catch {
      return error
    }
    throw CocoaError(.coderInvalidValue)  // decoded: the test input is wrong
  }

  static let settingsBody =
    #""paused":false,"retention":"days30","ignoredApps":[],"skippedTypes":[],"clickAction":"paste","screens":[]"#

  struct Row: Sendable, CustomTestStringConvertible {
    let name: String
    let json: String
    let expected: String
    var testDescription: String { name }
  }

  static let rows: [Row] = [
    Row(
      name: "unknown enum value",
      json:
        #"{"type":"settings.set","id":"r1","settings":{"paused":false,"retention":"\#(secret)","ignoredApps":[],"skippedTypes":[],"clickAction":"paste","screens":[]}}"#,
      expected: "$.settings.retention: invalid value"),
    Row(
      name: "unknown message type",
      json: #"{"type":"\#(secret)","id":"r1"}"#,
      expected: "$.type: invalid value"),
    Row(
      name: "wrong type in an array",
      json:
        #"{"type":"settings.set","id":"r1","settings":{"paused":false,"retention":"days7","ignoredApps":["ok",7],"skippedTypes":[],"clickAction":"paste","screens":[]}}"#,
      expected: "$.settings.ignoredApps[1]: wrong type"),
    Row(
      name: "wrong type holding the secret",
      json: #"{"type":"settings.get","id":{"x":"\#(secret)"}}"#,
      expected: "$.id: wrong type"),
    Row(
      name: "missing key",
      json: #"{"type":"settings.get"}"#,
      expected: "$.id: missing"),
    Row(
      name: "null for a required field",
      json: #"{"type":"settings.get","id":null}"#,
      expected: "$.id: missing value"),
    Row(
      name: "not JSON",
      json: #"{"type":"settings.get","id":"\#(secret)"#,
      expected: "$: not valid JSON"),
    Row(
      name: "nested in screens",
      json:
        #"{"type":"settings.set","id":"r1","settings":{"paused":false,"retention":"days7","ignoredApps":[],"skippedTypes":[],"clickAction":"paste","screens":[{"screenId":"s","mode":"\#(secret)"}]}}"#,
      expected: "$.settings.screens[0].mode: invalid value"),
  ]

  @Test(arguments: rows)
  func describesOnlyThePathAndTheKind(row: Row) throws {
    let error = try decodeError(row.json)
    let text = ProtocolErrorText.describe(error)
    #expect(text == row.expected)
    #expect(!text.contains(Self.secret))
  }

  /// Proves the risk is real, so the rows above test something: Foundation's
  /// own text for an unknown enum value repeats the value.
  @Test func foundationTextWouldLeakTheValue() throws {
    let error = try decodeError(Self.rows[0].json)
    #expect(String(describing: error).contains(Self.secret))
  }

  /// Every invalid fixture S1 shares between Swift and TS, both directions: the text holds
  /// none of the fixture's string values.
  @Test func noInvalidFixtureLeaksAValue() throws {
    let fixtures = try ProtocolFixtures.loadOrThrow("fixtures/invalid.json")
    #expect(!fixtures.isEmpty)
    for fixture in fixtures {
      let error: any Error
      do {
        _ = try fixture.decode()
        Issue.record("\(fixture.name) decoded")
        continue
      } catch let caught {
        error = caught
      }
      let text = ProtocolErrorText.describe(error)
      // A value that is also a field name ("text", "status") may appear as
      // a path key; that is the key, not the value.
      let keys = Set(text.split(whereSeparator: { ".[]: $".contains($0) }).map(String.init))
      for value in try stringLeaves(fixture.message) where value.count >= 4 && !keys.contains(value)
      {
        #expect(!text.contains(value), "\(fixture.name)")
      }
    }
  }

  @Test func errorsThatAreNotDecodingErrorsSayNothingMore() {
    #expect(ProtocolErrorText.describe(CocoaError(.fileReadCorruptFile)) == "$: invalid message")
  }

  func stringLeaves(_ data: Data) throws -> [String] {
    var found: [String] = []
    func walk(_ value: Any) {
      if let string = value as? String {
        found.append(string)
      } else if let array = value as? [Any] {
        array.forEach(walk)
      } else if let object = value as? [String: Any] {
        object.values.forEach(walk)
      }
    }
    walk(try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]))
    return found
  }
}
