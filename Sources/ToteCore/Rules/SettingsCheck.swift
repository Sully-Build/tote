import Foundation

/// Checks the limits that the schema states in words but neither decoder
/// enforces (S1 review item 4). The helper runs it on every `settings.set`
/// and refuses bad settings whole, so it never runs with a limit the host
/// did not mean (a size of 0 would skip every copy).
public enum SettingsCheck {
  /// The `maxItemSizeMB` range from the schema and DESIGN.md decision 24.
  public static let maxItemSizeMBRange = 1...250

  /// What is wrong with a setting. The text names the field and the rule,
  /// never a value the user typed (AGENTS.md rule 7), in the same
  /// `$.path: reason` form as the helper's decode errors.
  public struct Problem: Error, Equatable, Sendable {
    public var message: String
  }

  /// The first problem in the settings, or `nil` when they are fine.
  public static func problem(in settings: ToteProtocol.Settings) -> String? {
    if let size = settings.maxItemSizeMB, !maxItemSizeMBRange.contains(size) {
      return "$.settings.maxItemSizeMB: must be from 1 to 250, or absent"
    }
    return shortcutProblem(in: settings) ?? themeProblem(in: settings)
  }

  /// The `event.error` answer to a `settings.set` with bad settings, or
  /// `nil` when the settings are fine.
  public static func refusal(
    of settings: ToteProtocol.Settings, replyTo id: String
  ) -> ToteProtocol.ErrorEventMessage? {
    problem(in: settings).map {
      ToteProtocol.ErrorEventMessage(code: .badSettings, message: $0, replyTo: id)
    }
  }
}

extension CaptureRules {
  /// Bytes in one MB: the decimal megabyte Finder shows, so a file Finder
  /// lists as "5 MB" fits under a 5 MB limit.
  public static let bytesPerMB = 1_000_000

  /// The rules the host's settings ask for. Throws for settings that
  /// `SettingsCheck` refuses.
  ///
  /// `skipSecrets` (item R12) reaches the pattern checks only. Absent means
  /// on, so a host that never sends it keeps the safe default. The built-in
  /// types (AGENTS.md rule 6 and the password managers) do not depend on it:
  /// they live in `CaptureFilter.builtInSkippedTypes` and the watcher's fixed
  /// list, which no setting can reach.
  public init(settings: ToteProtocol.Settings) throws(SettingsCheck.Problem) {
    if let message = SettingsCheck.problem(in: settings) {
      throw SettingsCheck.Problem(message: message)
    }
    self.init(
      paused: settings.paused,
      maxItemBytes: settings.maxItemSizeMB.map { $0 * Self.bytesPerMB },
      ignoredApps: Set(settings.ignoredApps),
      skippedTypes: Set(settings.skippedTypes),
      checksSensitivePatterns: settings.skipSecrets ?? true)
  }
}
