import CoreGraphics
import Testing

@testable import ToteCore

/// Where each menu level goes on the screen (item R4a): at the right-click
/// point or under the three-dot button, kept on the screen near its edges,
/// and each submenu to the side of its row, on the left when the right has
/// no room. AppKit coordinates: origin bottom left, y up.
@Suite struct ToteMenuLayoutTests {
  static let screen = CGRect(x: 0, y: 0, width: 1512, height: 982)
  static let size = CGSize(width: 200, height: 300)
  static let gap = ToteMenuMetrics.anchorGap

  struct RootRow: Sendable, CustomTestStringConvertible {
    let name: String
    let anchor: CGRect
    let expected: CGRect
    var testDescription: String { name }
  }

  static let rootRows: [RootRow] = [
    RootRow(
      name: "a right click opens down and right of the point",
      anchor: CGRect(x: 500, y: 700, width: 0, height: 0),
      expected: CGRect(x: 500, y: 400, width: 200, height: 300)),
    RootRow(
      name: "a right click near the right edge opens to the left of the point",
      anchor: CGRect(x: 1400, y: 700, width: 0, height: 0),
      expected: CGRect(x: 1200, y: 400, width: 200, height: 300)),
    RootRow(
      name: "a right click near the bottom opens upward",
      anchor: CGRect(x: 500, y: 200, width: 0, height: 0),
      expected: CGRect(x: 500, y: 200, width: 200, height: 300)),
    RootRow(
      name: "the button: under it, left edges lined up",
      anchor: CGRect(x: 600, y: 760, width: 28, height: 28),
      expected: CGRect(x: 600, y: 760 - gap - 300, width: 200, height: 300)),
    RootRow(
      name: "the button near the right edge: right edges lined up",
      anchor: CGRect(x: 1450, y: 760, width: 28, height: 28),
      expected: CGRect(x: 1478 - 200, y: 760 - gap - 300, width: 200, height: 300)),
    RootRow(
      name: "the button near the bottom: above it",
      anchor: CGRect(x: 600, y: 100, width: 28, height: 28),
      expected: CGRect(x: 600, y: 128 + gap, width: 200, height: 300)),
    RootRow(
      name: "a point past the left edge: kept on the screen",
      anchor: CGRect(x: -40, y: 700, width: 0, height: 0),
      expected: CGRect(x: 0, y: 400, width: 200, height: 300)),
  ]

  @Test(arguments: rootRows)
  func theTopLevel(row: RootRow) {
    let frame = ToteMenuLayout.rootFrame(size: Self.size, anchor: row.anchor, screen: Self.screen)
    #expect(frame == row.expected)
  }

  struct AlignRow: Sendable, CustomTestStringConvertible {
    let name: String
    let anchor: CGRect
    let expected: CGRect
    var testDescription: String { name }
  }

  /// R4b UI review 1: a button at the right end of a panel (the preview's
  /// "…") opens its menu with right edges lined up, so the menu stays over
  /// the panel. Near the left edge it lines up left edges instead.
  static let trailingRows: [AlignRow] = [
    AlignRow(
      name: "trailing: right edges lined up under the button",
      anchor: CGRect(x: 1000, y: 760, width: 28, height: 28),
      expected: CGRect(x: 1028 - 200, y: 760 - gap - 300, width: 200, height: 300)),
    AlignRow(
      name: "trailing near the left edge: left edges lined up",
      anchor: CGRect(x: 40, y: 760, width: 28, height: 28),
      expected: CGRect(x: 40, y: 760 - gap - 300, width: 200, height: 300)),
    AlignRow(
      name: "trailing near the bottom: above it",
      anchor: CGRect(x: 1000, y: 100, width: 28, height: 28),
      expected: CGRect(x: 1028 - 200, y: 128 + gap, width: 200, height: 300)),
  ]

  @Test(arguments: trailingRows)
  func aTrailingTopLevel(row: AlignRow) {
    let frame = ToteMenuLayout.rootFrame(
      size: Self.size, anchor: row.anchor, screen: Self.screen, alignment: .trailing)
    #expect(frame == row.expected)
    let levels = [ToteMenuLevel(rows: [])]
    #expect(
      ToteMenuLayout.frames(
        of: levels, widths: [200], anchor: row.anchor, screen: Self.screen,
        alignment: .trailing
      ).first?.maxX
        == ToteMenuLayout.rootFrame(
          size: CGSize(width: 200, height: ToteMenuMetrics.height(of: [])), anchor: row.anchor,
          screen: Self.screen, alignment: .trailing
        ).maxX)
  }

  /// Taller than the room above and below the point: kept on the screen.
  @Test func aMenuTallerThanTheRoomStaysOnTheScreen() {
    let frame = ToteMenuLayout.rootFrame(
      size: CGSize(width: 200, height: 900), anchor: CGRect(x: 600, y: 500, width: 0, height: 0),
      screen: Self.screen)
    #expect(frame == CGRect(x: 600, y: 0, width: 200, height: 900))
  }

  /// A screen that is not the main one has its own origin.
  @Test func aSecondScreenKeepsTheMenuOnIt() {
    let external = CGRect(x: 1512, y: 0, width: 1000, height: 800)
    let frame = ToteMenuLayout.rootFrame(
      size: Self.size, anchor: CGRect(x: 2450, y: 790, width: 0, height: 0), screen: external)
    #expect(frame == CGRect(x: 2250, y: 490, width: 200, height: 300))
    #expect(external.contains(frame))
  }

  struct SubRow: Sendable, CustomTestStringConvertible {
    let name: String
    let parent: CGRect
    let row: CGRect
    let expected: CGRect
    let side: ToteMenuSide
    var testDescription: String { name }
  }

  static let overlap = ToteMenuMetrics.submenuOverlap
  static let pad = ToteMenuMetrics.padding
  static let subSize = CGSize(width: 160, height: 120)

  static let subRows: [SubRow] = [
    SubRow(
      name: "room on the right: to the right, first row level with its row",
      parent: CGRect(x: 500, y: 400, width: 200, height: 300),
      row: CGRect(x: 505, y: 600, width: 190, height: 24),
      expected: CGRect(x: 700 - overlap, y: 624 + pad - 120, width: 160, height: 120),
      side: .right),
    SubRow(
      name: "no room on the right: flips to the left",
      parent: CGRect(x: 1300, y: 400, width: 200, height: 300),
      row: CGRect(x: 1305, y: 600, width: 190, height: 24),
      expected: CGRect(x: 1300 + overlap - 160, y: 624 + pad - 120, width: 160, height: 120),
      side: .left),
    SubRow(
      name: "near the bottom: moved up to stay on the screen",
      parent: CGRect(x: 500, y: 10, width: 200, height: 300),
      row: CGRect(x: 505, y: 40, width: 190, height: 24),
      expected: CGRect(x: 700 - overlap, y: 0, width: 160, height: 120),
      side: .right),
    SubRow(
      name: "no room on either side: the side with more room, kept on the screen",
      parent: CGRect(x: 40, y: 400, width: 1420, height: 300),
      row: CGRect(x: 45, y: 600, width: 1410, height: 24),
      expected: CGRect(x: 1512 - 160, y: 624 + pad - 120, width: 160, height: 120),
      side: .right),
  ]

  @Test(arguments: subRows)
  func aSubmenu(row: SubRow) {
    let placed = ToteMenuLayout.submenuFrame(
      size: Self.subSize, parent: row.parent, row: row.row, screen: Self.screen)
    #expect(placed.frame == row.expected)
    #expect(placed.side == row.side)
  }

  /// Rows from the top, each separator thinner, inside the padding.
  @Test func rowFramesStackFromTheTop() {
    let kinds: [ToteMenuRowKind] = [.item, .separator, .submenu]
    let height = ToteMenuMetrics.height(of: kinds)
    #expect(
      height == 2 * ToteMenuMetrics.rowHeight + ToteMenuMetrics.separatorHeight + 2 * Self.pad)
    let frame = CGRect(x: 10, y: 100, width: 200, height: height)
    let rows = ToteMenuLayout.rowFrames(kinds, in: frame)
    #expect(rows[0] == CGRect(x: 10, y: frame.maxY - Self.pad - 24, width: 200, height: 24))
    #expect(rows[1].maxY == rows[0].minY)
    #expect(rows[1].height == ToteMenuMetrics.separatorHeight)
    #expect(rows[2].maxY == rows[1].minY)
    #expect(rows[2].minY == frame.minY + Self.pad)
  }

  /// Every open level at once: the root at the anchor, Categories to its
  /// right, or to its left at the right edge of the screen.
  @Test func everyOpenLevelIsPlaced() {
    var state = ToteMenuState(menu: ToteMenuFixtures.menu, highlights: [8, 0])
    let levels = state.levels
    let anchor = CGRect(x: 500, y: 900, width: 0, height: 0)
    let frames = ToteMenuLayout.frames(
      of: levels, widths: [200, 160], anchor: anchor, screen: Self.screen)
    #expect(frames.count == 2)
    #expect(frames[0].origin.x == 500 && frames[0].maxY == 900)
    #expect(frames[1].minX == frames[0].maxX - Self.overlap)
    let flipped = ToteMenuLayout.frames(
      of: levels, widths: [200, 160], anchor: CGRect(x: 1250, y: 900, width: 0, height: 0),
      screen: Self.screen)
    #expect(flipped[1].maxX == flipped[0].minX + Self.overlap)
    state.setFrames(frames)
    #expect(state.frames == frames)
  }

  /// The host's corner radius, capped so a menu never looks like a pill;
  /// a square host stays square.
  @Test(arguments: [(16.0, 12.0), (8.0, 8.0), (0.0, 0.0), (32.0, 12.0)])
  func theCornerRadiusFollowsTheHost(host: Double, expected: Double) {
    #expect(ToteMenuMetrics.cornerRadius(host: host) == CGFloat(expected))
  }
}
