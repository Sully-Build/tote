import Testing

@testable import ToteCore

/// JSON is an object or an array that parses whole. Bare values (`42`,
/// `"hi"`, `true`) and near-JSON (JavaScript objects, JSON lines) are not.
struct JSONDetectionTests {
  static let jsonSamples: [String] = [
    #"{"name": "tote", "version": "0.0.0", "private": true}"#,
    """
    {
      "compilerOptions": {
        "strict": true,
        "target": "ES2022"
      },
      "include": ["src"]
    }
    """,
    #"[1, 2, 3]"#,
    #"[{"id": 1, "tags": []}, {"id": 2, "tags": ["a"]}]"#,
    "{}",
    "  []\n",
    #"{"message": "TypeError: x is undefined", "level": "error"}"#,
    #"{"emoji": "😀", "jp": "東京"}"#,
    // Foundation's parser takes a trailing comma. Near enough to JSON to tag.
    #"{"a": 1,}"#,
  ]

  static let notJSONSamples: [String] = [
    "42",
    #""hello""#,
    "true",
    "null",
    "{name: 'tote'}",
    #"{"a": 1}"# + "\n" + #"{"a": 2}"#,
    "[x] buy milk",
    "[1, 2",
    "{ this is not json }",
  ]

  @Test(arguments: jsonSamples)
  func isJSON(_ text: String) {
    let detection = ContentDetector.detect(
      DetectionInput(types: ["public.utf8-plain-text"], text: text))
    #expect(detection == Detection(kind: .json, tags: [.json]))
  }

  @Test(arguments: notJSONSamples)
  func notAJSON(_ text: String) {
    let detection = ContentDetector.detect(
      DetectionInput(types: ["public.utf8-plain-text"], text: text))
    #expect(detection.kind != .json)
    #expect(!detection.tags.contains(.json))
  }

  /// Parsing a huge copy on every capture would stall the helper, so JSON is
  /// only checked up to a size limit. Over it, the copy is plain text.
  @Test func jsonOverTheSizeLimitIsNotParsed() {
    let item = #"{"k":"v"},"#
    let count = ContentDetector.jsonByteLimit / item.utf8.count + 1
    let text = "[" + String(repeating: item, count: count) + #"{"k":"v"}]"#
    #expect(text.utf8.count > ContentDetector.jsonByteLimit)
    let detection = ContentDetector.detect(
      DetectionInput(types: ["public.utf8-plain-text"], text: text))
    #expect(detection.kind != .json)
  }
}
