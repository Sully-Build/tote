import Foundation

/// Where a card's picture comes from. A blob is a file path (AGENTS.md
/// rule 4); a small image kept inline in the database is its bytes.
public enum ShelfImage: Sendable, Equatable, Hashable {
  case file(URL)
  case data(Data)
}

/// A clip plus the few extra things its card needs that are not columns of
/// `clips` (the picture of an image, the names of copied files). The
/// `ShelfSource` reads them, so the card itself never touches the store.
public struct ShelfItem: Sendable, Equatable {
  public var clip: Clip
  /// The first image representation, for an image clip.
  public var image: ShelfImage?
  /// The first few file names of a file clip, in pasteboard order.
  public var fileNames: [String]
  /// How many files the copy holds (can be more than `fileNames`).
  public var fileCount: Int
  /// The categories the clip is in, in shelf order (S12: the card's
  /// "Add to category" menu ticks them).
  public var categoryIDs: [ClipCategory.ID]
  /// Where the first file of a file clip is (item R8: the card shows its
  /// picture). Only the first: a copy of 10,000 files asks for one picture.
  public var firstFileURL: URL?
  /// The clip's stored auto-tags (item R13: the card's tag labels).
  public var tags: Set<AutoTag>

  public init(
    clip: Clip, image: ShelfImage? = nil, fileNames: [String] = [], fileCount: Int = 0,
    categoryIDs: [ClipCategory.ID] = [], firstFileURL: URL? = nil, tags: Set<AutoTag> = []
  ) {
    self.clip = clip
    self.image = image
    self.fileNames = fileNames
    self.fileCount = fileCount
    self.categoryIDs = categoryIDs
    self.firstFileURL = firstFileURL
    self.tags = tags
  }
}

extension ShelfItem {
  /// The item as the shelf keeps it once its card is built: without its
  /// text and OCR text, which the card already holds (bounded) or never
  /// draws (R14b, AUDIT 6: the text was held twice per loaded card).
  ///
  /// A clip's text never changes under the same id (the store keeps one
  /// clip per content), so comparing items without text still finds a
  /// changed clip: its pins, favourite, categories, time or files changed.
  /// OCR text can change, but no card draws it.
  var keptOnShelf: ShelfItem {
    var item = self
    item.clip.text = nil
    item.clip.ocrText = nil
    return item
  }
}

/// An sRGB colour, each part 0...1.
public struct ShelfColor: Sendable, Equatable, Hashable {
  public var red: Double
  public var green: Double
  public var blue: Double
  public var alpha: Double

  public init(red: Double, green: Double, blue: Double, alpha: Double = 1) {
    self.red = red
    self.green = green
    self.blue = blue
    self.alpha = alpha
  }

  /// `#rgb`, `#rgba`, `#rrggbb` or `#rrggbbaa`, the `#` optional. Anything
  /// else is `nil`, and the card shows the text without paint.
  ///
  /// S5's `ContentDetector.parseColor` (not merged when S10 was built)
  /// knows more formats; the shelf should switch to it once S5 lands so a
  /// colour the detector accepts always gets its paint.
  public init?(hex text: String) {
    var digits = Substring(text)
    if digits.first == "#" { digits = digits.dropFirst() }
    guard [3, 4, 6, 8].contains(digits.count), digits.allSatisfy(\.isASCIIHexDigit) else {
      return nil
    }
    let short = digits.count <= 4
    let values: [Double] = stride(from: 0, to: digits.count, by: short ? 1 : 2).map { start in
      let from = digits.index(digits.startIndex, offsetBy: start)
      let part = String(digits[from..<digits.index(from, offsetBy: short ? 1 : 2)])
      let value = Int(part, radix: 16) ?? 0
      return Double(short ? value * 17 : value) / 255
    }
    self.init(
      red: values[0], green: values[1], blue: values[2], alpha: values.count == 4 ? values[3] : 1)
  }
}

extension Character {
  fileprivate var isASCIIHexDigit: Bool {
    guard let ascii = asciiValue else { return false }
    return (48...57).contains(ascii) || (65...70).contains(ascii) || (97...102).contains(ascii)
  }
}

/// The body of a card, per kind.
public enum ShelfCardContent: Sendable, Equatable, Hashable {
  /// Plain text, trimmed.
  case text(String)
  /// Code or JSON, drawn in monospace with its indentation kept.
  case code(String)
  /// The whole address of a link.
  case link(String)
  /// The colour fills the card. `nil` when the text did not parse.
  case color(ShelfColor?)
  case image(ShelfImage?)
  case files(count: Int)
}

/// Everything one card draws (DESIGN.md section 3: full-bleed content,
/// title, age, source-app icon, `^⌘N` badge). Built from a clip by
/// `init(_:now:slot:)`; the view makes no choice of its own.
public struct ShelfCard: Sendable, Equatable, Identifiable {
  public let id: Clip.ID
  public let kind: ClipKind
  public let title: String
  /// "1 min ago".
  public private(set) var age: String
  public let content: ShelfCardContent
  /// Bundle id, for the app icon.
  public let sourceAppID: String?
  public let sourceAppName: String?
  /// "^⌘3" for one of the 10 newest clips.
  public private(set) var shortcut: String?
  public let isFavourite: Bool
  public let isPinned: Bool
  /// The categories the clip is in, in shelf order.
  public private(set) var categoryIDs: [ClipCategory.ID]
  /// The first file of a file card, whose picture the card shows (item
  /// R8). `nil` for every other kind.
  public let firstFileURL: URL?
  /// Small grey labels next to the age, at most `ShelfTagLabel.limit`
  /// (item R13). A click on one filters the shelf to its tag.
  public let tagLabels: [ShelfTagLabel]

  /// A line under the picture in the body: "12 files" for a copy of
  /// several files. Fixed digit grouping, so it does not change with the
  /// Mac's region.
  public var caption: String? {
    guard case .files(let count) = content, count > 1 else { return nil }
    let shown = min(count, Self.fileCountCap)
    return shown.formatted(.number.grouping(.automatic).locale(Locale(identifier: "en_US")))
      + (count > Self.fileCountCap ? "+" : "") + " files"
  }

  /// Files a card counts at most; the store reads one more row to know
  /// there are more ("10,000+ files"). The same cap as the preview panel,
  /// so the two never disagree.
  public static let fileCountCap = PreviewLimits.fileCountCap

  /// Whether the footer shows `title`. Text and code cards already show
  /// their text in the body, so their first line is not repeated below it.
  public var showsTitle: Bool {
    switch content {
    case .text: false
    case .code: kind == .json
    default: true
    }
  }

  /// The card never reads or keeps more of the clip text than this many
  /// unicode scalars. Without a size limit a clip can hold hundreds of
  /// megabytes; scanning or drawing all of it would freeze the shelf on
  /// every redraw.
  ///
  /// 1,024 (R14b, AUDIT 6): a card draws at most 6 lines of 13 pt text (7
  /// of code, 3 of a link) in a card at most 411 pt wide (two minimum grid
  /// cards and a gap). At about 3 pt for the thinnest glyph that is under
  /// 800 scalars. The old 4,096 kept 4 times what can show, for every
  /// loaded card: 10,000 long non-Latin clips held about 120 MB of card
  /// text. The preview reads the full text from the store on demand
  /// (`PreviewLimits`), and search runs in the store, so neither needs it.
  public static let scanLimit = 1_024
  /// Longer titles are cut with "…". The view cuts again to its width.
  public static let titleLimit = 120

  public init(_ item: ShelfItem, now: Date, slot: QuickPasteSlot?) {
    let clip = item.clip
    id = clip.id
    kind = clip.kind
    age = RelativeTime.text(for: clip.copiedAt, now: now)
    sourceAppID = clip.sourceApp
    sourceAppName = clip.sourceAppName
    shortcut = slot?.label
    isFavourite = clip.isFavourite
    isPinned = clip.isPinned
    categoryIDs = item.categoryIDs
    firstFileURL = clip.kind == .file ? item.firstFileURL : nil
    tagLabels = ShelfTagLabel.labels(for: item.tags)

    let text = clip.text.map(Self.bounded) ?? ""
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    switch clip.kind {
    case .text:
      title = Self.firstLine(of: text) ?? "Text"
      content = .text(trimmed)
    case .code:
      title = Self.firstLine(of: text) ?? "Code"
      content = .code(Self.trimmingBlankLines(text))
    case .json:
      title = "JSON"
      content = .code(Self.trimmingBlankLines(text))
    case .link:
      title = Self.host(of: trimmed) ?? Self.cut(trimmed.isEmpty ? "Link" : trimmed)
      content = .link(trimmed)
    case .color:
      title = trimmed.isEmpty ? "Color" : Self.cut(trimmed)
      content = .color(ShelfColor(hex: trimmed))
    case .image:
      title = Self.firstLine(of: text) ?? "Image"
      content = .image(item.image)
    case .file:
      title = item.fileNames.first.map(Self.cut) ?? "File"
      content = .files(count: max(item.fileCount, item.fileNames.count))
    }
  }

  /// This card as it reads at `now` with `slot`, in only the categories
  /// that still exist (R14d). A refresh does not read the cards below the
  /// first page again, and their clips' text, picture and files cannot
  /// change under the same id; their age, badge and categories can (time
  /// moves on, a new copy takes a badge, a category is deleted). A pin, a
  /// star or a category the shelf sets is read again instead
  /// (`ShelfModel.refresh(changed:)`).
  func restamped(
    copiedAt: Date, now: Date, slot: QuickPasteSlot?, categories: Set<ClipCategory.ID>
  ) -> ShelfCard {
    var card = self
    card.age = RelativeTime.text(for: copiedAt, now: now)
    card.shortcut = slot?.label
    card.categoryIDs.removeAll { !categories.contains($0) }
    return card
  }

  /// At most `scanLimit` unicode scalars, in whole characters. Counted in
  /// scalars, not in characters: one character can hold any number of
  /// combining marks, so a character prefix is not bounded.
  ///
  /// Never cut inside a character (R14b review round 1): a family emoji is
  /// 7 scalars, a flag 2, an accented letter 2, and a cut one draws as a
  /// broken emoji or a lone accent. A text of `scanLimit` scalars or more
  /// may already be cut (the store reads the same prefix), so its last
  /// character goes, unless it is the only one: a single character longer
  /// than the cap keeps its cut start (the base letter and its first marks)
  /// rather than nothing.
  static func bounded(_ text: String) -> String {
    let prefix = text.unicodeScalars.prefix(scanLimit)
    var kept = String(String.UnicodeScalarView(prefix))
    guard prefix.count == scanLimit, kept.count > 1 else { return kept }
    kept.removeLast()
    return kept
  }

  static func firstLine(of text: String) -> String? {
    for line in text.split(whereSeparator: \.isNewline) {
      let trimmed = line.trimmingCharacters(in: .whitespaces)
      if !trimmed.isEmpty { return cut(trimmed) }
    }
    return nil
  }

  static func cut(_ text: String) -> String {
    text.count > titleLimit ? text.prefix(titleLimit) + "…" : text
  }

  /// Leading and trailing blank lines go; indentation stays.
  static func trimmingBlankLines(_ text: String) -> String {
    let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
    let isBlank: (Substring) -> Bool = { $0.allSatisfy(\.isWhitespace) }
    guard let first = lines.firstIndex(where: { !isBlank($0) }),
      let last = lines.lastIndex(where: { !isBlank($0) })
    else { return "" }
    return lines[first...last].joined(separator: "\n")
  }

  static func host(of text: String) -> String? {
    guard let host = URL(string: text)?.host(), !host.isEmpty else { return nil }
    return cut(host.hasPrefix("www.") ? String(host.dropFirst(4)) : host)
  }
}
