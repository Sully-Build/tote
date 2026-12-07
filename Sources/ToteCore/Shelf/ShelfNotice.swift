import Foundation

/// The one-time notice (DESIGN.md decision 15): Tote is on by default, so
/// the first time the user opens the shelf it says what Tote saves, what it
/// skips, what more permissions add, and where to turn it off. It stays
/// until the user presses "Got it", then never shows again.
///
/// It shows inside the shelf, not as a window of its own: the helper never
/// takes focus from the app in front (AGENTS.md rule 5), and the shelf is
/// the one place the user has chosen to look at.
public struct ShelfNotice: Sendable, Equatable {
  public let title: String
  public let lines: [String]
  public let button: String

  /// A host name longer than this would not fit on one line of the shelf.
  public static let hostNameMaxLength = 40

  /// `hostName` is the app that runs Tote (for example "Sully"), which owns
  /// Tote's settings (DESIGN.md decision 18). Without a usable name the
  /// last line says it in general words.
  public static func firstRun(hostName: String?) -> ShelfNotice {
    let name = hostName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    let whereToTurnOff =
      name.isEmpty || name.count > hostNameMaxLength
      ? "To pause Tote or turn it off, open the settings of the app that runs it."
      : "To pause Tote or turn it off, open \(name) Settings."
    return ShelfNotice(
      title: "Tote is saving your clipboard history",
      lines: [
        "Passwords and other private copies are skipped.",
        "More permissions unlock more: Accessibility pastes with Enter, Screen Recording captures text.",
        whereToTurnOff,
      ],
      button: "Got it")
  }
}

/// Remembers that the user has seen the notice, across helper runs. Behind
/// a protocol so tests use memory, not the store on disk.
public protocol NoticeLedger: Sendable {
  func hasSeenFirstRunNotice() -> Bool
  func markFirstRunNoticeSeen()
}

/// The ledger in the clip store's settings table, so it lives in the
/// host's data dir with the history: a new data dir is a new first run.
public struct StoreNoticeLedger: NoticeLedger {
  public static let key = "notice.firstRun.seen"
  public let store: ClipStore

  public init(store: ClipStore) {
    self.store = store
  }

  /// A store that cannot be read counts as "not seen": showing the notice
  /// again is better than never telling the user that Tote saves copies.
  public func hasSeenFirstRunNotice() -> Bool {
    (try? store.setting(Bool.self, forKey: Self.key)) == true
  }

  /// A failed write only means the notice shows again next run.
  public func markFirstRunNoticeSeen() {
    try? store.setSetting(true, forKey: Self.key)
  }
}
