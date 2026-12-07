import Foundation
import Testing

@testable import ToteCore

/// R14b (AUDIT 6): a loaded card keeps its text once, and only as much as
/// a card can draw. Before, each card's 4,096-scalar prefix was held twice
/// (in `ShelfModel.items` and in the card): 22.7 MB of strings at 10,000
/// cards in the R14 benchmark, about 240 MB for 10,000 long non-Latin
/// clips. Checked by byte counts, not by time.
@MainActor @Suite struct ShelfTextMemoryTests {
  static let latin = String(repeating: "invoice server deploy ", count: 2_000)  // 44 KB
  /// 3 UTF-8 bytes a scalar: the worst bytes per scalar in common text.
  static let cjk = String(repeating: "請求書の送付先を確認してください", count: 500)
  /// One character of many scalars: a character prefix would not bound it.
  static let marks = "e" + String(repeating: "\u{301}", count: 20_000)
  static let lines = String(repeating: "\n", count: 3_000) + "late first line"

  /// Text a card can show: 6 lines of 13 pt text in a card at most 411 pt
  /// wide (two minimum grid cards and a gap), at about 3 pt for the
  /// thinnest glyph, is under 800 scalars; code shows 7 monospaced lines,
  /// a link 3 lines. The cap keeps a margin over that and no more.
  @Test func aCardReadsAtMost1024Scalars() {
    #expect(ShelfCard.scanLimit == 1_024)
  }

  /// R14b review round 1: the cap never cuts inside a character. A family
  /// emoji is 7 scalars, a flag 2, an accented letter 2; a cut inside one
  /// draws a broken emoji or a lone accent. The store's prefix may already
  /// end inside a character, so a text of the cap's length or more loses
  /// its last character too.
  struct WholeCharacters: Sendable, CustomTestStringConvertible {
    let name: String
    let text: String
    /// Every character the card keeps must be this one.
    let unit: Character
    var testDescription: String { name }
  }

  @Test(arguments: [
    WholeCharacters(name: "family emoji", text: String(repeating: "👨‍👩‍👧‍👦", count: 200), unit: "👨‍👩‍👧‍👦"),
    WholeCharacters(name: "skin tones", text: String(repeating: "👋🏽", count: 700), unit: "👋🏽"),
    WholeCharacters(name: "flags", text: String(repeating: "🇵🇹", count: 600), unit: "🇵🇹"),
    WholeCharacters(
      name: "combining accents", text: String(repeating: "e\u{301}", count: 700), unit: "e\u{301}"),
    WholeCharacters(name: "CJK", text: String(repeating: "請", count: 3_000), unit: "請"),
    WholeCharacters(name: "Devanagari", text: String(repeating: "कि", count: 700), unit: "कि"),
  ])
  func theCapNeverCutsInsideACharacter(_ row: WholeCharacters) {
    // Shifted by one scalar too, so the cut also falls inside a character
    // made of an even number of scalars.
    for shift in 0...1 {
      let text = String(repeating: "x", count: shift) + row.text
      // As the card gets it from the store (cut at the cap in scalars),
      // and whole.
      let storePrefix = String(
        String.UnicodeScalarView(text.unicodeScalars.prefix(ShelfCard.scanLimit)))
      for given in [storePrefix, text] {
        let kept = ShelfCard.bounded(given)
        #expect(kept.unicodeScalars.count <= ShelfCard.scanLimit, "\(row.name) +\(shift)")
        #expect(kept.count > shift, "\(row.name) +\(shift)")
        #expect(kept.dropFirst(shift).allSatisfy { $0 == row.unit }, "\(row.name) +\(shift)")
      }
    }
  }

  /// One character longer than the cap cannot be kept whole; its cut start
  /// (the base letter with its first marks) is still drawn, never nothing.
  @Test func aSingleCharacterLongerThanTheCapKeepsItsStart() {
    let kept = ShelfCard.bounded(Self.marks)
    #expect(kept.unicodeScalars.count == ShelfCard.scanLimit)
    #expect(kept.unicodeScalars.first == "e")
  }

  /// A text under the cap is never touched, whatever it ends with.
  @Test func aShortTextIsKeptAsItIs() {
    for text in ["", "a", "👨‍👩‍👧‍👦", "e\u{301}", String(repeating: "x", count: ShelfCard.scanLimit - 1)] {
      #expect(ShelfCard.bounded(text) == text)
    }
  }

  /// Every kind with every hard text: the card's text fits the cap, and a
  /// text under the cap is not changed by it.
  @Test(arguments: [ClipKind.text, .code, .json, .link, .color])
  func aCardHoldsAtMostTheCap(kind: ClipKind) {
    for text in [Self.latin, Self.cjk, Self.marks, Self.lines, "short \(kind)"] {
      let clip = ShelfModelTests.clip(1, text, kind: kind)
      let card = ShelfCard(ShelfItem(clip: clip), now: ShelfModelTests.now, slot: nil)
      // The body and the title each come from the bounded text.
      #expect(Self.scalars(of: card) <= 2 * ShelfCard.scanLimit)
      if text.unicodeScalars.count < ShelfCard.scanLimit {
        let full = ShelfCard.bounded(text)
        #expect(full == text)
      }
    }
  }

  /// Every kind the shelf loads: once its card is built, the model keeps no
  /// text of its own, and the cards are the ones the full text builds.
  @Test func theModelKeepsTheTextOnlyInTheCards() async {
    let clips: [Clip] = [
      ShelfModelTests.clip(1, Self.latin),
      ShelfModelTests.clip(2, Self.cjk),
      ShelfModelTests.clip(3, "func f() {\n  return 1\n}", kind: .code),
      ShelfModelTests.clip(4, "https://example.com/a", kind: .link),
      ShelfModelTests.clip(5, "#FF8800", kind: .color),
      {
        var image = ShelfModelTests.clip(6, "Screenshot", kind: .image)
        image.ocrText = Self.latin
        return image
      }(),
      ShelfModelTests.clip(7, Self.marks),
    ]
    let model = ShelfModel(
      source: FakeShelfSource(clips), now: { ShelfModelTests.now },
      calendar: ShelfModelTests.calendar)
    model.opened()
    await model.settle()

    #expect(model.items.count == clips.count)
    #expect(model.items.allSatisfy { $0.clip.text == nil && $0.clip.ocrText == nil })
    for clip in clips {
      let expected = ShelfCard(ShelfItem(clip: clip), now: ShelfModelTests.now, slot: nil)
      #expect(model.cards.first { $0.id == clip.id }?.content == expected.content)
    }
  }

  /// The byte count of a full history scrolled to the end: about 4 bytes
  /// times the cap per card at most, never a second copy.
  @Test func textBytesOfAThousandLongClipsStayUnderTheCap() async {
    let clips = (1...1_000).map { id in
      ShelfModelTests.clip(Clip.ID(id), id % 2 == 0 ? Self.cjk : Self.latin)
    }
    let model = ShelfModel(
      source: FakeShelfSource(clips), now: { ShelfModelTests.now },
      calendar: ShelfModelTests.calendar)
    model.opened()
    await model.settle()
    while let last = model.cards.last?.id, model.cards.count < clips.count {
      model.cardAppeared(last)
      await model.settle()
    }
    #expect(model.cards.count == clips.count)

    let itemBytes = model.items.reduce(0) {
      $0 + ($1.clip.text?.utf8.count ?? 0) + ($1.clip.ocrText?.utf8.count ?? 0)
    }
    let cardBytes = model.cards.reduce(0) { $0 + Self.bytes(of: $1) }
    #expect(itemBytes == 0)
    // 500 Latin cards of about 1,150 bytes (body and title) and 500 CJK
    // cards of about 3,440: 2.29 MB. With the old 4,096 cap: about 8.6 MB.
    #expect(cardBytes <= 2_400_000)
  }

  /// A delete shows the other cards again from what the model kept. A card
  /// whose age text changed since it was built must not come back empty.
  @Test func aDeleteKeepsTheOtherCardsText() async {
    let clock = ManualClock(ShelfModelTests.now)
    let clips = [
      ShelfModelTests.clip(1, "first text"), ShelfModelTests.clip(2, "second text"),
      ShelfModelTests.clip(3, "third text"),
    ]
    let model = ShelfModel(
      source: FakeShelfSource(clips), scheduler: FakeScheduler(), now: { clock.now },
      calendar: ShelfModelTests.calendar)
    model.opened()
    await model.settle()
    let before = model.cards.map(\.content)
    clock.advance(seconds: 3_600)

    model.delete(2)

    #expect(model.cards.map(\.id) == [1, 3])
    #expect(model.cards.map(\.content) == [before[0], before[2]])
  }

  static func scalars(of card: ShelfCard) -> Int {
    card.title.unicodeScalars.count + Self.body(of: card).unicodeScalars.count
  }

  static func bytes(of card: ShelfCard) -> Int {
    card.title.utf8.count + Self.body(of: card).utf8.count
  }

  static func body(of card: ShelfCard) -> String {
    switch card.content {
    case .text(let text), .code(let text), .link(let text): text
    default: ""
    }
  }
}
