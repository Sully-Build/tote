import Testing

@testable import ToteCore

/// Detection runs on every capture, and `NSRegularExpression` has no time
/// limit, so a pattern that backtracks badly on one long line would stall
/// the helper for seconds (review round 1 measured 16 to 34 s). Each input
/// here is one adversarial line of about 64 Ki characters (the scan limit)
/// with no spaces in its body, built from the characters the patterns look
/// for. Measured locally in a debug build: about 70 ms for `detect`, under
/// 60 ms for each pattern group, when run alone. In a full parallel
/// `swift test` run on a loaded machine, up to 0.5 s. The budget is about 10
/// times that, so a busy runner passes and a backtracking pattern (16 s and
/// more) fails.
struct DetectionSpeedTests {
  static let budget = Duration.seconds(5)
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
  /// the characters patterns repeat, so each `TagPatterns` and
  /// `CodePatterns` pattern meets its own separator characters.
  static let grid: [Input] = {
    let prefixes = [
      "", "  at ", "@", "x@", "\tfrom ", "#1 ", "1 ", "To ", "me@host:", "  File \"",
      "TypeError", "2026-12-07 ", "$ ", "zsh: ", "| ", "let x", "<a ", "@State(", "(",
    ]
    let bodies = [
      "a/", "/", "a.", "a", "1", "1:", ":1", "a::", "(a", "0xaaaaaa", "a.go", "\\", "a=",
      "ERROR", "a@", "\"", "[a", "|",
    ]
    return prefixes.flatMap { prefix in
      bodies.map { body in
        Input(
          label: "\(prefix.debugDescription) + \(body.debugDescription)", text: line(prefix, body))
      }
    }
  }()

  @Test(arguments: measured + grid)
  func detectionStaysFast(_ input: Input) {
    expectWithinBudget(Self.budget) {
      ContentDetector.detect(DetectionInput(types: ["public.utf8-plain-text"], text: input.text))
    }
  }

  /// Each pattern group on the raw long line, so a backtracking pattern is
  /// caught even though `contentTags` leaves long lines out of the frame,
  /// prompt and command-output checks.
  @Test(arguments: measured + grid)
  func everyPatternGroupIsLinear(_ input: Input) {
    for pattern in TagPatterns.all {
      expectWithinBudget(Self.budget) { pattern.count(input.text) }
    }
    expectWithinBudget(Self.budget) { ContentDetector.isCode(input.text) }
  }
}
