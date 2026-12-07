import Foundation
import Testing

@testable import ToteCore

@Suite struct WireTextTests {
  static let a16382 = String(repeating: "a", count: 16382)
  static let a16383 = String(repeating: "a", count: 16383)
  static let a16384 = String(repeating: "a", count: 16384)

  struct Row: Sendable, CustomTestStringConvertible {
    let name: String
    let text: String
    let limit: Int
    let expected: String
    var testDescription: String { name }
  }

  // Expected values are worked out by hand from the UTF-16 length of each
  // character: "a" is 1 unit, "😀" and "🇫🇷"'s halves are 2 units each
  // ("🇫🇷" is one character of 4 units), "é" written as e + U+0301 is one
  // character of 2 units.
  static let rows: [Row] = [
    Row(name: "empty", text: "", limit: 16384, expected: ""),
    Row(name: "short text is kept", text: "hello", limit: 16384, expected: "hello"),
    Row(name: "exactly the limit is kept", text: a16384, limit: 16384, expected: a16384),
    Row(name: "one unit over is cut", text: a16384 + "a", limit: 16384, expected: a16384),
    Row(
      name: "emoji that ends exactly at the limit is kept", text: a16382 + "😀", limit: 16384,
      expected: a16382 + "😀"),
    Row(
      name: "emoji across the limit is dropped whole", text: a16383 + "😀", limit: 16384,
      expected: a16383),
    Row(
      name: "accent across the limit is dropped with its letter",
      text: a16383 + "e\u{301}", limit: 16384, expected: a16383),
    Row(
      name: "flag across the limit is dropped whole", text: a16382 + "🇫🇷", limit: 16384,
      expected: a16382),
    Row(name: "small limit, cut before emoji", text: "ab😀c", limit: 3, expected: "ab"),
    Row(name: "small limit, emoji fits", text: "ab😀c", limit: 4, expected: "ab😀"),
    Row(name: "zero limit", text: "abc", limit: 0, expected: ""),
    Row(
      name: "one character longer than the limit gives empty text", text: "🇫🇷", limit: 3,
      expected: ""),
  ]

  @Test(arguments: rows)
  func cutKeepsWholeCharactersWithinTheLimit(row: Row) {
    let cut = WireText.cut(row.text, toUTF16: row.limit)
    #expect(cut == row.expected)
    #expect(cut.utf16.count <= row.limit)
  }

  @Test func defaultLimitIsTheSchemaLimit() {
    #expect(WireText.limit == 16384)
    #expect(WireText.cut(Self.a16383 + "😀") == Self.a16383)
  }

  /// The cut text must pass the generated encoder's own length check, so
  /// the helper never sends a clip the protocol refuses.
  @Test func cutClipTextAlwaysEncodes() throws {
    let long = String(repeating: "😀", count: 9000)  // 18000 units
    let clip = ToteProtocol.Clip.forHost(id: "c1", kind: .text, text: long, paths: [])
    #expect(clip.text == String(repeating: "😀", count: 8192))
    let data = try JSONEncoder().encode(clip)
    let back = try JSONDecoder().decode(ToteProtocol.Clip.self, from: data)
    #expect(back == clip)
  }

  @Test func clipWithoutTextStaysWithoutText() {
    let clip = ToteProtocol.Clip.forHost(
      id: "c2", kind: .image, text: nil, paths: ["/tmp/x.png"], sourceApp: "com.example")
    #expect(
      clip
        == ToteProtocol.Clip(
          id: "c2", kind: .image, paths: ["/tmp/x.png"], sourceApp: "com.example"))
  }
}
