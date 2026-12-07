import Testing

@testable import ToteCore

/// Detection runs on every capture, and `NSRegularExpression` has no time
/// limit, so a pattern that backtracks badly on one long line would stall
/// the helper for seconds (review round 1 measured 16 to 34 s). Each input
/// here is one adversarial line of about 64 Ki characters with no spaces in
/// its body, built from the characters the patterns look for. The budget
/// is generous for a debug build on CI and far below a second.
struct DetectionSpeedTests {
  static let budget = Duration.milliseconds(500)
  static let length = ContentDetector.scanCharacterLimit

  struct Input: CustomTestStringConvertible, Sendable {
    let label: String
    let text: String
    var testDescription: String { label }
  }

  static func line(_ prefix: String, _ unit: String, suffix: String = "") -> String {
    prefix + String(repeating: unit, count: (length - prefix.count) / unit.count) + suffix
  }

  /// The inputs the reviewer measured.
  static let measured: [Input] = [
    Input(label: "V8 frame: at + a/ repeated", text: line("  at ", "a/")),
    Input(label: "Firefox frame: @ + / repeated", text: line("@", "/")),
    Input(label: "Firefox frame: x@ + a. repeated", text: line("x@", "a.")),
    Input(
      label: "long URL with @, then text", text: line("https://a.com/@", "a/", suffix: " x")),
    Input(label: "one-line email list", text: line("", "alice.smith@example.com,")),
  ]

  /// Every line-start prefix a pattern keys on, times every body made of
  /// the characters patterns repeat. Covers each `TagPatterns` and
  /// `CodePatterns` pattern with its own separator characters.
  static let grid: [Input] = {
    let prefixes = [
      "", "  at ", "\tat ", "@", "x@", "\tfrom ", "#1 ", "1 ", "To ", "me@host:", "  File \"",
      "Error ", "TypeError", "[", "2026-12-07 ", "$ ", "zsh: ", "| ", "  ", "SELECT ", "let x",
      "<a ", "@State(", "(",
    ]
    let bodies = [
      "a/", "/", "a.", "a", "1", "1:", ":1", "a::", "(a", "a(", "0xaaaaaa", "0x", "a.go", "\\",
      "a-", "a=", "1-", "ERROR", "a@", "'", "\"", "[a", "|",
    ]
    return prefixes.flatMap { prefix in
      bodies.map { body in
        Input(label: "\(prefix.debugDescription) + \(body.debugDescription)", text: line(prefix, body))
      }
    }
  }()

  @Test(arguments: measured + grid)
  func detectionStaysFast(_ input: Input) {
    let clock = ContinuousClock()
    let elapsed = clock.measure {
      _ = ContentDetector.detect(DetectionInput(types: ["public.utf8-plain-text"], text: input.text))
      // Run the tag and code passes too, even when detection stops early.
      _ = ContentDetector.contentTags(input.text)
      _ = ContentDetector.isCode(input.text)
    }
    #expect(elapsed < Self.budget, "\(elapsed)")
  }
}
