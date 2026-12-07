/// A small grey label next to a card's age that names one of the clip's
/// auto-tags (item R13, user decision Q18). A click on it filters the shelf
/// to that tag, the same as typing `filter` in the search box.
///
/// Only the content tags get a label. The kind tags (`json`, `url`,
/// `color`, `code`) repeat what the card already shows (a JSON card says
/// "JSON"), and their `@` words filter the kind, not the tag, so a label
/// for them would say nothing new.
public struct ShelfTagLabel: Sendable, Hashable, Identifiable {
  public let tag: AutoTag
  /// Short, lower-case words: "error", "stack trace", "output".
  public let text: String
  /// What a click types: one of `SearchQuery.tagWords`, with its `@`. One
  /// word, so the search box reads it back as this tag and nothing else.
  public let filter: String

  public var id: AutoTag { tag }

  /// At most this many labels per card: more would crowd the footer of a
  /// 200 pt card, and the second already says most of what a third would.
  public static let limit = 2

  /// Which labels show first. An error is what a user hunts for most; a
  /// stack trace says more than "output" about a copy that is both.
  public static let priority: [AutoTag] = [.error, .stackTrace, .terminalOutput]

  /// `nil` for a tag that never gets a label (the kind tags).
  public init?(_ tag: AutoTag) {
    switch tag {
    case .error: (text, filter) = ("error", "@error")
    case .stackTrace: (text, filter) = ("stack trace", "@stacktrace")
    case .terminalOutput: (text, filter) = ("output", "@output")
    case .json, .url, .color, .code: return nil
    }
    self.tag = tag
  }

  /// The labels a clip with these tags shows, in `priority` order, at most
  /// `limit`.
  public static func labels(for tags: Set<AutoTag>) -> [ShelfTagLabel] {
    Array(priority.lazy.filter(tags.contains).compactMap(ShelfTagLabel.init).prefix(limit))
  }

  /// The search box text after a click on this label. A search in progress
  /// is kept and the filter goes after it: the clicked card matches that
  /// search, so the shelf narrows and the card stays. When the box already
  /// filters by this tag, nothing changes. An open quote is closed first;
  /// else it would swallow the filter as plain text and the shelf would
  /// search for the words "@error" instead.
  public func searchText(adding current: String) -> String {
    if SearchQuery.parse(current).tags.contains(tag) { return current }
    let kept = String(current.reversed().drop(while: \.isWhitespace).reversed())
    if kept.isEmpty { return filter }
    let added = kept + " " + filter
    if SearchQuery.parse(added).tags.contains(tag) { return added }
    return kept + "\" " + filter
  }
}
