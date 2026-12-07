import Testing

@testable import ToteCore

/// Settings to rules, and the settings check the helper runs on
/// `settings.set` (S1 review item 4: `maxItemSizeMB` is 1 to 250).
@Suite struct SettingsRulesTests {
  static func settings(
    paused: Bool = false, maxItemSizeMB: Int? = nil, ignoredApps: [String] = [],
    skippedTypes: [String] = []
  ) -> ToteProtocol.Settings {
    ToteProtocol.Settings(
      paused: paused, retention: .days30, maxItemSizeMB: maxItemSizeMB, ignoredApps: ignoredApps,
      skippedTypes: skippedTypes, clickAction: .paste, screens: [])
  }

  static let sizeCases: [(Int?, Bool)] = [
    (nil, true), (1, true), (5, true), (250, true),
    (0, false), (-1, false), (251, false), (Int.max, false), (Int.min, false),
  ]

  @Test(arguments: sizeCases)
  func maxItemSizeIsOneTo250(size: Int?, valid: Bool) {
    let problem = SettingsCheck.problem(in: Self.settings(maxItemSizeMB: size))
    #expect((problem == nil) == valid)
    if !valid {
      #expect(problem == "$.settings.maxItemSizeMB: must be from 1 to 250, or absent")
    }
  }

  @Test func badSettingsBecomeABadSettingsError() {
    let reply = SettingsCheck.refusal(of: Self.settings(maxItemSizeMB: 0), replyTo: "r7")
    #expect(
      reply
        == ToteProtocol.ErrorEventMessage(
          code: .badSettings, message: "$.settings.maxItemSizeMB: must be from 1 to 250, or absent",
          replyTo: "r7"))
    #expect(SettingsCheck.refusal(of: Self.settings(maxItemSizeMB: 1), replyTo: "r8") == nil)
  }

  @Test func rulesComeFromTheSettings() throws {
    let rules = try CaptureRules(
      settings: Self.settings(
        paused: true, maxItemSizeMB: 5, ignoredApps: ["com.example.Vault"],
        skippedTypes: ["public.png"]))
    #expect(
      rules
        == CaptureRules(
          paused: true, maxItemBytes: 5_000_000, ignoredApps: ["com.example.vault"],
          skippedTypes: ["public.png"], checksSensitivePatterns: true))
  }

  /// MB here is the decimal megabyte Finder shows: a file Finder lists as
  /// "5 MB" fits under a 5 MB limit.
  @Test(arguments: [(1, 1_000_000), (250, 250_000_000)])
  func megabytesAreDecimal(mb: Int, bytes: Int) throws {
    #expect(try CaptureRules(settings: Self.settings(maxItemSizeMB: mb)).maxItemBytes == bytes)
  }

  @Test func noSizeSettingMeansNoLimit() throws {
    #expect(try CaptureRules(settings: Self.settings(maxItemSizeMB: nil)).maxItemBytes == nil)
  }

  @Test(arguments: [0, 251])
  func rulesRefuseBadSettings(size: Int) {
    #expect(throws: SettingsCheck.Problem.self) {
      try CaptureRules(settings: Self.settings(maxItemSizeMB: size))
    }
  }

  /// The settings the helper starts with pass the check.
  @Test func emptySettingsPass() {
    #expect(SettingsCheck.problem(in: Self.settings()) == nil)
  }
}
