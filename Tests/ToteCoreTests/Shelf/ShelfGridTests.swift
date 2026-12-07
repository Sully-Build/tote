import CoreGraphics
import Testing

@testable import ToteCore

/// The expanded view's grid (BUILD_PLAN S12): how many columns fit, how big
/// each card is, and where the arrow keys go when day sections break rows.
@Suite struct ShelfGridMetricsTests {
  static let shelfCard = CGSize(width: 240, height: 172)

  @Test(arguments: [
    // (width, columns, card width) with 12 pt gaps and a 200 pt minimum.
    // 14-inch notch: 756 body - 2 x 16 padding = 724. (724 + 12) / 212 = 3.47.
    (CGFloat(724), 3, CGFloat(233)),  // (724 - 24) / 3 = 233.3, rounded down
    (CGFloat(580), 2, CGFloat(284)),  // the 640 minimum notch less padding
    (CGFloat(1220), 5, CGFloat(234)),  // a 2560-wide screen: (1220 - 48) / 5
    (CGFloat(200), 1, CGFloat(200)),  // exactly one minimum card
    (CGFloat(412), 2, CGFloat(200)),  // exactly two with one gap
    (CGFloat(411), 1, CGFloat(411)),  // one point short of two
    (CGFloat(150), 1, CGFloat(150)),  // narrower than one card: it shrinks
    (CGFloat(0), 1, CGFloat(0)),  // no width yet (first layout pass)
    (CGFloat(-20), 1, CGFloat(0)),  // never negative
  ])
  func columnsFillTheWidth(width: CGFloat, columns: Int, cardWidth: CGFloat) {
    let metrics = ShelfGridMetrics(width: width, cardShape: Self.shelfCard)
    #expect(metrics.columns == columns)
    #expect(metrics.cardSize.width == cardWidth)
  }

  /// Grid cards keep the shelf card's shape, so a picture is cropped the
  /// same way in both sizes.
  @Test func cardsKeepTheShelfCardShape() {
    let metrics = ShelfGridMetrics(width: 724, cardShape: Self.shelfCard)
    // 233 x 172 / 240 = 166.98
    #expect(metrics.cardSize.height == 167)
  }

  @Test func theRowsAddUpToTheWidthGiven() {
    for width in stride(from: CGFloat(200), through: 1600, by: 37) {
      let metrics = ShelfGridMetrics(width: width, cardShape: Self.shelfCard)
      let used =
        CGFloat(metrics.columns) * metrics.cardSize.width
        + CGFloat(metrics.columns - 1) * ShelfGridMetrics.spacing
      #expect(used <= width, "width \(width)")
      #expect(width - used < CGFloat(metrics.columns), "width \(width)")
    }
  }
}

@Suite struct ShelfGridNavigationTests {
  /// Sections of 5, 2 and 4 cards in 3 columns:
  ///
  ///     Today      0  1  2
  ///                3  4
  ///     Yesterday  5  6
  ///     Older      7  8  9
  ///                10
  static let grid = ShelfGrid(sectionStarts: [0, 5, 7], count: 11, columns: 3)

  @Test(arguments: [
    // (from, move, to); nil means "above the top row" (focus goes to search)
    (0, ShelfMove.up, nil as Int?),
    (2, .up, nil),
    (3, .up, 0),
    (4, .up, 1),
    (5, .up, 3),  // first row of a section: the last row of the one above
    (6, .up, 4),
    (7, .up, 5),
    (9, .up, 6),  // the row above is shorter: its last card
    (10, .up, 7),
    (0, .down, 3),
    (1, .down, 4),
    (2, .down, 4),  // the row below is shorter: its last card
    (3, .down, 5),  // last row of a section: the first row of the next
    (4, .down, 6),
    (6, .down, 8),
    (8, .down, 10),
    (10, .down, 10),  // the bottom row: stay
    (9, .down, 10),
    // Left and right read across rows and sections, like the shelf.
    (3, .previous, 2),
    (4, .next, 5),
    (0, .previous, 0),
    (10, .next, 10),
    (6, .first, 0),
    (6, .last, 10),
  ])
  func arrowsMoveThroughTheGrid(from: Int, move: ShelfMove, to: Int?) {
    #expect(Self.grid.index(moving: move, from: from) == to)
  }

  @Test func oneColumnIsAList() {
    let grid = ShelfGrid(sectionStarts: [0, 2], count: 4, columns: 1)
    #expect(grid.index(moving: .down, from: 0) == 1)
    #expect(grid.index(moving: .down, from: 1) == 2)
    #expect(grid.index(moving: .up, from: 2) == 1)
    #expect(grid.index(moving: .up, from: 0) == nil)
  }

  @Test func sectionsComeFromTheDayHeadersOfTheEntries() {
    let titles: [String?] = ["Today", nil, nil, "Yesterday", "Older", nil]
    #expect(ShelfGrid.sectionStarts(titles) == [0, 3, 4])
    #expect(ShelfGrid.sectionStarts([]) == [])
    // The first card always starts a section, header or not.
    #expect(ShelfGrid.sectionStarts([nil, nil]) == [0])
  }

  @Test func anEmptyGridHasNowhereToGo() {
    let grid = ShelfGrid(sectionStarts: [], count: 0, columns: 3)
    #expect(grid.index(moving: .down, from: 0) == nil)
    #expect(grid.index(moving: .next, from: 0) == nil)
  }

  /// Worst case (AGENTS.md): a huge loaded history, one card per section
  /// (every card on its own day) and in one section. A key press must not
  /// walk every card.
  @Test func movingInAHugeGridIsQuick() {
    let count = 200_000
    let oneSection = ShelfGrid(sectionStarts: [0], count: count, columns: 4)
    let allSections = ShelfGrid(sectionStarts: Array(0..<count), count: count, columns: 4)
    expectWithinBudget(.milliseconds(250)) {
      for index in stride(from: 0, to: count, by: 997) {
        _ = oneSection.index(moving: .down, from: index)
        _ = oneSection.index(moving: .up, from: index)
        _ = allSections.index(moving: .down, from: index)
        _ = allSections.index(moving: .up, from: index)
      }
    }
    #expect(allSections.index(moving: .up, from: count - 1) == count - 2)
    #expect(oneSection.index(moving: .down, from: count - 5) == count - 1)
  }
}

@MainActor @Suite struct ShelfSectionTests {
  static func entry(_ id: Clip.ID, _ title: String?) -> ShelfEntry {
    let clip = ShelfModelTests.clip(id)
    return ShelfEntry(
      card: ShelfCard(ShelfItem(clip: clip), now: ShelfModelTests.now, slot: nil),
      sectionTitle: title)
  }

  @Test func theGridGroupsCardsUnderTheirDayHeaders() {
    let entries = [
      Self.entry(1, "Today"), Self.entry(2, nil), Self.entry(3, "Yesterday"),
      Self.entry(4, "Older"), Self.entry(5, nil),
    ]
    let sections = ShelfSection.group(entries)
    #expect(sections.map(\.title) == ["Today", "Yesterday", "Older"])
    #expect(sections.map { $0.entries.map(\.id) } == [[1, 2], [3], [4, 5]])
    // Named by the first card, so a section keeps its identity when cards
    // above it load or go.
    #expect(sections.map(\.id) == [1, 3, 4])
  }

  @Test func noCardsNoSections() {
    #expect(ShelfSection.group([]).isEmpty)
  }
}
