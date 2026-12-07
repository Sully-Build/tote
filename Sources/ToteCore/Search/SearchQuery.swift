/// What the user asked the search box for (DESIGN.md section 2, "Search").
///
/// The search box text gives free-text terms and `@` filters; the category
/// comes from the chip row, not from the text.
public struct SearchQuery: Sendable, Equatable {
  /// Every term must be found in the clip's text or OCR text, ignoring case.
  /// A term may hold spaces (it was quoted).
  public var terms: [String]
  /// From `@type` tokens. Empty means any kind; several mean any of them.
  public var kinds: Set<ClipKind>
  /// From `@tag` tokens (`@error`, `@stacktrace`, `@output`). A clip
  /// matches when it has every one of them. Empty means any tags.
  public var tags: Set<AutoTag>
  /// From `@app` tokens, lower-cased. A clip matches when its app name or
  /// bundle id holds one of these. Empty means any app.
  public var apps: Set<String>
  /// The category chip. `nil` means every clip.
  public var category: ClipCategory.ID?
  /// The favourites chip (S10): only clips marked favourite.
  public var favouritesOnly: Bool
  /// The screenshots chip (S10): clips S14 marked as screenshots (from the
  /// screenshot folder), and images that macOS's screenshot tool put on the
  /// clipboard (`ScreenshotSource.bundleIDs`).
  public var screenshotsOnly: Bool

  public init(
    terms: [String] = [], kinds: Set<ClipKind> = [], tags: Set<AutoTag> = [],
    apps: Set<String> = [], category: ClipCategory.ID? = nil, favouritesOnly: Bool = false,
    screenshotsOnly: Bool = false
  ) {
    self.terms = terms
    self.kinds = kinds
    self.tags = tags
    self.apps = apps
    self.category = category
    self.favouritesOnly = favouritesOnly
    self.screenshotsOnly = screenshotsOnly
  }

  /// Reads the search box text. It never fails: the user types it one key
  /// at a time, so every half-typed state must still give a usable query.
  ///
  /// - Words split on white space. `"two words"` (straight or smart quotes)
  ///   is one term; an open quote runs to the end of the text.
  /// - A word that starts with an unquoted `@` is a filter. If its name is a
  ///   type word (`@image`, `@links`, `@colour`, see `kindWords`) it filters
  ///   by kind; if it is a tag word (`@error`, `@stacktrace`, see
  ///   `tagWords`) it filters by auto-tag; any other name (`@Finder`,
  ///   `@"Visual Studio"`) filters by app. A lone `@` is ignored, so typing
  ///   `@` does not empty the shelf.
  /// - `@` inside a word (`ana@example.com`) is plain text.
  public static func parse(_ text: String, category: ClipCategory.ID? = nil) -> SearchQuery {
    var query = SearchQuery(category: category)
    for word in words(in: text) {
      if word.isFilter {
        let name = word.text.lowercased()
        if name.isEmpty { continue }
        if let kind = kindWords[name] {
          query.kinds.insert(kind)
        } else if let tag = tagWords[name] {
          query.tags.insert(tag)
        } else {
          query.apps.insert(name)
        }
      } else if !word.text.isEmpty {
        query.terms.append(word.text)
      }
    }
    return query
  }

  /// The words that name a kind after `@`: each kind's own name, its plural,
  /// and common other spellings.
  static let kindWords: [String: ClipKind] = [
    "text": .text, "texts": .text,
    "link": .link, "links": .link, "url": .link, "urls": .link,
    "image": .image, "images": .image,
    "file": .file, "files": .file,
    "color": .color, "colors": .color, "colour": .color, "colours": .color,
    "code": .code,
    "json": .json,
  ]

  /// The words that name an auto-tag after `@` (audit finding 3). Only the
  /// tags that are not also kinds: `@json`, `@url`, `@color` and `@code`
  /// keep meaning the kind. `@terminal` is left to the app filter, since
  /// Terminal is an app the user filters by; `@output` names the tag.
  static let tagWords: [String: AutoTag] = [
    "error": .error, "errors": .error,
    "stacktrace": .stackTrace, "stacktraces": .stackTrace, "stack-trace": .stackTrace,
    "output": .terminalOutput, "terminal-output": .terminalOutput,
  ]

  private struct Word {
    var text = ""
    /// Started with an unquoted `@` (which is not part of `text`).
    var isFilter = false
  }

  /// The straight quote and the smart quotes a macOS text field can swap
  /// in for it as the user types.
  private static let quoteMarks: Set<Character> = ["\"", "\u{201C}", "\u{201D}"]

  private static func words(in text: String) -> [Word] {
    var words: [Word] = []
    var current: Word?
    var inQuotes = false
    for character in text {
      if quoteMarks.contains(character) {
        inQuotes.toggle()
        if current == nil { current = Word() }
      } else if character.isWhitespace && !inQuotes {
        if let word = current { words.append(word) }
        current = nil
      } else if current == nil && character == "@" {
        // `current == nil` already means "not inside quotes": an opening
        // quote always starts a word, so a quoted `@` never gets here.
        current = Word(isFilter: true)
      } else {
        current = current ?? Word()
        current?.text.append(character)
      }
    }
    if let word = current { words.append(word) }
    return words
  }
}
