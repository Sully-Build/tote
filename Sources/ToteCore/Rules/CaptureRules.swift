import Foundation

/// The user's capture rules (DESIGN.md section 2, "Rules"; decision 24), in
/// the form the filter checks them.
///
/// Built from the host's settings with `init(settings:)`, which refuses
/// settings that break their documented limits, so a bad size limit can
/// never reach the filter. The built-in skipped types are not here on
/// purpose: they live in `CaptureFilter.builtInSkippedTypes`, so no setting
/// can remove them.
public struct CaptureRules: Equatable, Sendable {
  /// Capture is paused: every copy is skipped, and none is read.
  public var paused: Bool
  /// The largest copy that is stored, in bytes. `nil`: no limit.
  public var maxItemBytes: Int?
  /// Bundle ids, lowercased: bundle ids do not depend on case, and the host
  /// may send them as the user typed them.
  public var ignoredApps: Set<String>
  /// Pasteboard types the user skips, on top of the built-in list. Exact
  /// match, as the pasteboard reports them (the watcher compares the same
  /// way).
  public var skippedTypes: Set<String>
  /// Card numbers, private keys, API keys and `.env` secrets in copied text.
  /// On by default (BUILD_PLAN S4); the host turns it off with `skipSecrets`
  /// (item R12).
  public var checksSensitivePatterns: Bool

  public init(
    paused: Bool = false,
    maxItemBytes: Int? = nil,
    ignoredApps: Set<String> = [],
    skippedTypes: Set<String> = [],
    checksSensitivePatterns: Bool = true
  ) {
    self.paused = paused
    self.maxItemBytes = maxItemBytes
    self.ignoredApps = Set(ignoredApps.map(Self.normalizedBundleID).filter { !$0.isEmpty })
    self.skippedTypes = skippedTypes.filter { !$0.isEmpty }
    self.checksSensitivePatterns = checksSensitivePatterns
  }

  /// Types the watcher (S3) should skip before it reads any content, on top
  /// of its own fixed set (the three nspasteboard.org markers): the rest of
  /// the built-in list and the user's list.
  public var extraSkippedTypes: Set<String> {
    CaptureFilter.builtInSkippedTypes.subtracting(CaptureFilter.nspasteboardMarkers)
      .union(skippedTypes)
  }

  static func normalizedBundleID(_ id: String) -> String {
    id.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
  }
}
