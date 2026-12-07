import Testing

@testable import ToteCore

/// User rules: pause, ignored apps, max item size, and the order of checks
/// (BUILD_PLAN S4).
@Suite struct CaptureFilterRuleTests {
  static let text = "public.utf8-plain-text"
  static let mb = 1_000_000

  static let cases: [(String, CopyCandidate, CaptureRules, CopyDecision)] = [
    // Pause.
    ("paused", CopyCandidate(types: [text]), CaptureRules(paused: true), .skip(.paused)),
    ("not paused", CopyCandidate(types: [text]), CaptureRules(paused: false), .keep),
    // Ignored apps: bundle id, any case, spaces around the setting ignored.
    (
      "ignored app", CopyCandidate(types: [text], sourceAppBundleID: "com.example.Vault"),
      CaptureRules(ignoredApps: ["com.example.Vault"]), .skip(.ignoredApp("com.example.vault"))
    ),
    (
      "ignored app, other case",
      CopyCandidate(types: [text], sourceAppBundleID: "COM.EXAMPLE.VAULT"),
      CaptureRules(ignoredApps: [" com.example.vault "]), .skip(.ignoredApp("com.example.vault"))
    ),
    (
      "other app", CopyCandidate(types: [text], sourceAppBundleID: "com.example.Notes"),
      CaptureRules(ignoredApps: ["com.example.Vault"]), .keep
    ),
    (
      "ignored id is only a prefix",
      CopyCandidate(types: [text], sourceAppBundleID: "com.example.VaultHelper"),
      CaptureRules(ignoredApps: ["com.example.Vault"]), .keep
    ),
    (
      "source app unknown", CopyCandidate(types: [text], sourceAppBundleID: nil),
      CaptureRules(ignoredApps: ["com.example.Vault"]), .keep
    ),
    (
      "blank ignore entry never matches a blank source",
      CopyCandidate(types: [text], sourceAppBundleID: ""), CaptureRules(ignoredApps: [""]), .keep
    ),
    // Max item size: the limit itself is kept, one byte more is skipped.
    (
      "at the limit", CopyCandidate(types: [text], byteCount: 5 * mb),
      CaptureRules(maxItemBytes: 5 * mb), .keep
    ),
    (
      "one byte over", CopyCandidate(types: [text], byteCount: 5 * mb + 1),
      CaptureRules(maxItemBytes: 5 * mb), .skip(.tooLarge(byteCount: 5 * mb + 1, limit: 5 * mb))
    ),
    (
      "no limit", CopyCandidate(types: [text], byteCount: 900 * mb),
      CaptureRules(maxItemBytes: nil),
      .keep
    ),
    // Order: pause first, then types, then app, then size, then patterns.
    (
      "pause before types", CopyCandidate(types: [text, "org.nspasteboard.ConcealedType"]),
      CaptureRules(paused: true), .skip(.paused)
    ),
    (
      "types before app",
      CopyCandidate(types: [text, "org.nspasteboard.ConcealedType"], sourceAppBundleID: "a.b"),
      CaptureRules(ignoredApps: ["a.b"]), .skip(.sensitiveType("org.nspasteboard.ConcealedType"))
    ),
    (
      "app before size", CopyCandidate(types: [text], sourceAppBundleID: "a.b", byteCount: 9 * mb),
      CaptureRules(maxItemBytes: mb, ignoredApps: ["a.b"]), .skip(.ignoredApp("a.b"))
    ),
    (
      "size before patterns",
      CopyCandidate(types: [text], byteCount: 2 * mb, texts: ["-----BEGIN PRIVATE KEY-----"]),
      CaptureRules(maxItemBytes: mb), .skip(.tooLarge(byteCount: 2 * mb, limit: mb))
    ),
    // Pattern checks: on by default, and can be turned off.
    (
      "patterns on by default",
      CopyCandidate(types: [text], texts: ["-----BEGIN PRIVATE KEY-----"]),
      CaptureRules(), .skip(.sensitiveContent(.privateKey))
    ),
    (
      "patterns off", CopyCandidate(types: [text], texts: ["-----BEGIN PRIVATE KEY-----"]),
      CaptureRules(checksSensitivePatterns: false), .keep
    ),
    (
      "pattern in the second item",
      CopyCandidate(types: [text], texts: ["hello", "-----BEGIN PRIVATE KEY-----"]), CaptureRules(),
      .skip(.sensitiveContent(.privateKey))
    ),
    ("plain text kept", CopyCandidate(types: [text], texts: ["hello"]), CaptureRules(), .keep),
  ]

  @Test(arguments: cases)
  func rulesDecide(
    name: String, candidate: CopyCandidate, rules: CaptureRules, expected: CopyDecision
  ) {
    #expect(CaptureFilter.decide(candidate, rules: rules) == expected, "\(name)")
  }

  /// Pause is decided before any read, so a paused watcher reads nothing.
  @Test func pauseIsDecidedBeforeReading() {
    #expect(
      CaptureFilter.decideBeforeReading(types: [Self.text], rules: CaptureRules(paused: true))
        == .skip(.paused))
  }
}
