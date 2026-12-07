import Foundation
import Testing

@testable import ToteCore

/// What each card shows: title, body, colour, badge, age (BUILD_PLAN S10,
/// "card per type"). The view only draws these values.
@Suite struct ShelfCardTests {
  static let now = Date(timeIntervalSince1970: 1_800_000_000)

  static func clip(
    _ kind: ClipKind, text: String?, id: Clip.ID = 1, age: TimeInterval = 90,
    app: String? = "com.apple.TextEdit", appName: String? = "TextEdit", ocr: String? = nil,
    favourite: Bool = false, pinned: Bool = false
  ) -> Clip {
    Clip(
      id: id, contentHash: "h\(id)", kind: kind, text: text, ocrText: ocr, sourceApp: app,
      sourceAppName: appName, copiedAt: now.addingTimeInterval(-age), isPinned: pinned,
      isFavourite: favourite, isScreenshot: false)
  }

  static func card(_ item: ShelfItem, slot: QuickPasteSlot? = nil) -> ShelfCard {
    ShelfCard(item, now: now, slot: slot)
  }

  static func card(_ clip: Clip, slot: QuickPasteSlot? = nil) -> ShelfCard {
    card(ShelfItem(clip: clip), slot: slot)
  }

  // MARK: title and body per kind

  static let titleCases: [(ClipKind, String?, String, ShelfCardContent)] = [
    // Text: the first line that is not blank, trimmed.
    (.text, "Hello world", "Hello world", .text("Hello world")),
    (
      .text, "\n\n   Dear Ana,\nThanks for the call.\n", "Dear Ana,",
      .text("Dear Ana,\nThanks for the call.")
    ),
    (.text, "   \n\t\n", "Text", .text("")),
    (.text, nil, "Text", .text("")),
    // Code and JSON keep their indentation and show in monospace.
    (.code, "\n    let x = 1\n    print(x)\n", "let x = 1", .code("    let x = 1\n    print(x)")),
    (.json, "{\n  \"a\": 1\n}", "JSON", .code("{\n  \"a\": 1\n}")),
    // Link: the host without "www.", the body is the whole address.
    (
      .link, " https://www.example.com/a/b?c=1 ", "example.com",
      .link("https://www.example.com/a/b?c=1")
    ),
    (
      .link, "https://docs.swift.org/swift-book", "docs.swift.org",
      .link("https://docs.swift.org/swift-book")
    ),
    // A link that does not parse shows its text.
    (.link, "not a url", "not a url", .link("not a url")),
    // Colour: the text as copied; the card is the colour.
    (
      .color, "#E07A5F", "#E07A5F",
      .color(ShelfColor(red: 224 / 255, green: 122 / 255, blue: 95 / 255, alpha: 1))
    ),
    (
      .color, " #abc ", "#abc",
      .color(ShelfColor(red: 170 / 255, green: 187 / 255, blue: 204 / 255, alpha: 1))
    ),
    // A colour the parser does not know still gets a card, without paint.
    (.color, "papayawhip", "papayawhip", .color(nil)),
    // Image: its text if it has one, else "Image".
    (.image, nil, "Image", .image(nil)),
    (.image, "Screenshot 2027-01-15", "Screenshot 2027-01-15", .image(nil)),
  ]

  @Test(arguments: titleCases)
  func titleAndBody(kind: ClipKind, text: String?, title: String, content: ShelfCardContent) {
    let card = Self.card(Self.clip(kind, text: text))
    #expect(card.title == title)
    #expect(card.content == content)
    #expect(card.kind == kind)
  }

  /// Text and code cards show their text in the body, so the footer does
  /// not repeat its first line. Every other card names itself there.
  @Test func onlyCardsWithoutTextInTheBodyShowATitle() {
    let shown = ClipKind.allCases.filter { Self.card(Self.clip($0, text: "x")).showsTitle }
    #expect(shown == [.link, .image, .file, .color, .json])
  }

  @Test func anImageCardShowsItsImage() {
    let image = ShelfImage.file(URL(fileURLWithPath: "/blobs/abc"))
    let card = Self.card(ShelfItem(clip: Self.clip(.image, text: nil), image: image))
    #expect(card.content == .image(image))
  }

  @Test func aFileCardNamesTheFirstFileAndCountsThemAll() {
    let one = Self.card(
      ShelfItem(clip: Self.clip(.file, text: nil), fileNames: ["Report.pdf"], fileCount: 1))
    #expect(one.title == "Report.pdf")
    #expect(one.content == .files(count: 1))

    let three = Self.card(
      ShelfItem(clip: Self.clip(.file, text: nil), fileNames: ["a.png", "b.png"], fileCount: 3))
    // The count is in the body, so a long first name cannot cut it off.
    #expect(three.title == "a.png")
    #expect(three.content == .files(count: 3))

    #expect(one.caption == nil)
    #expect(three.caption == "3 files")
    let many = Self.card(
      ShelfItem(
        clip: Self.clip(.file, text: nil), fileNames: ["a.png"], fileCount: ShelfCard.fileCountCap))
    #expect(many.caption == "10,000 files")
    // The store counts to one past the cap (S10 review finding 2).
    let overCap = Self.card(
      ShelfItem(
        clip: Self.clip(.file, text: nil), fileNames: ["a.png"],
        fileCount: ShelfCard.fileCountCap + 1))
    #expect(overCap.caption == "10,000+ files")

    let unknown = Self.card(ShelfItem(clip: Self.clip(.file, text: nil)))
    #expect(unknown.title == "File")
  }

  // MARK: footer

  @Test func theFooterHasTheAgeTheAppAndTheBadge() {
    let card = Self.card(
      Self.clip(.text, text: "a", id: 9, age: 90, favourite: true, pinned: true),
      slot: QuickPasteSlot(digit: 3))
    #expect(card.id == 9)
    #expect(card.age == "1 min ago")
    #expect(card.sourceAppID == "com.apple.TextEdit")
    #expect(card.sourceAppName == "TextEdit")
    #expect(card.shortcut == "^⌘3")
    #expect(card.isFavourite)
    #expect(card.isPinned)

    let plain = Self.card(Self.clip(.text, text: "a", app: nil, appName: nil))
    #expect(plain.shortcut == nil)
    #expect(plain.sourceAppID == nil)
    #expect(!plain.isFavourite)
  }

  // MARK: colour parsing

  static let colorCases: [(String, ShelfColor?)] = [
    ("#000", ShelfColor(red: 0, green: 0, blue: 0, alpha: 1)),
    ("#FFF", ShelfColor(red: 1, green: 1, blue: 1, alpha: 1)),
    ("#f008", ShelfColor(red: 1, green: 0, blue: 0, alpha: 136 / 255)),
    ("#81B29A", ShelfColor(red: 129 / 255, green: 178 / 255, blue: 154 / 255, alpha: 1)),
    ("81B29A", ShelfColor(red: 129 / 255, green: 178 / 255, blue: 154 / 255, alpha: 1)),
    ("#3D405B80", ShelfColor(red: 61 / 255, green: 64 / 255, blue: 91 / 255, alpha: 128 / 255)),
    ("#12345", nil),
    ("#GGGGGG", nil),
    ("#", nil),
    ("", nil),
    ("rgb(1, 2, 3)", nil),
    // Full-width digits are not hex digits.
    ("#１２３", nil),
  ]

  @Test(arguments: colorCases)
  func hexColour(text: String, expected: ShelfColor?) {
    #expect(ShelfColor(hex: text) == expected)
  }

  // MARK: worst case (AGENTS.md testing rules)

  /// The card reads only a fixed prefix of the clip text, so a huge copy
  /// (there is no size limit when `maxItemSizeMB` is absent) costs the same
  /// as a short one. Shapes: one long line, no separators at all, one
  /// character with millions of combining marks (one grapheme), and
  /// millions of blank lines before the first word.
  @Test func aHugeClipBuildsItsCardInBoundedTime() {
    let size = 8_000_000
    let shapes: [(String, String)] = [
      ("one long line", String(repeating: "lorem ipsum ", count: size / 12)),
      ("no separators", String(repeating: "x", count: size)),
      ("one grapheme", "e" + String(repeating: "\u{301}", count: size / 2)),
      ("blank lines first", String(repeating: "\n", count: size) + "word"),
    ]
    for (name, text) in shapes {
      for kind in [ClipKind.text, .code, .json, .link, .color, .image] {
        let card = expectWithinBudget(.milliseconds(250)) {
          Self.card(Self.clip(kind, text: text))
        }
        #expect(card.title.count <= ShelfCard.titleLimit + 1, "\(name)")
        switch card.content {
        case .text(let body), .code(let body), .link(let body):
          #expect(body.unicodeScalars.count <= ShelfCard.scanLimit, "\(name)")
        default:
          break
        }
      }
    }
  }

  @Test func aLongTitleIsCutWithAnEllipsis() {
    let card = Self.card(Self.clip(.text, text: String(repeating: "a", count: 500)))
    #expect(card.title == String(repeating: "a", count: ShelfCard.titleLimit) + "…")
  }

  // MARK: tag labels (item R13)

  /// The card carries the labels `ShelfTagLabel` picks from the clip's
  /// stored tags; the view only draws them.
  @Test func aCardCarriesItsTagLabels() {
    var item = ShelfItem(
      clip: Self.clip(.text, text: "TypeError: x is undefined\n    at f (a.js:1:2)"))
    item.tags = [.terminalOutput, .stackTrace, .error]
    let card = Self.card(item)
    #expect(card.tagLabels.map(\.tag) == [.error, .stackTrace])
    #expect(card.tagLabels.map(\.text) == ["error", "stack trace"])
  }

  @Test func aCardWithoutTagsHasNoLabels() {
    #expect(Self.card(Self.clip(.text, text: "Hello")).tagLabels.isEmpty)
    var json = ShelfItem(clip: Self.clip(.json, text: "{}"))
    json.tags = [.json]
    #expect(Self.card(json).tagLabels.isEmpty)
  }
}
