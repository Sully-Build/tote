import CoreGraphics
import Testing

@testable import ToteCore

/// Hold, drag, release (item R7): the press that opens the menu (right
/// click, Control-click, the three dots) may be held, dragged onto a row
/// and released to pick it, as in a macOS context menu. A quick click only
/// opens the menu. The opening release picks only when the press was held
/// `ToteMenuTiming.holdToPick` or moved more than
/// `ToteMenuMetrics.dragToPick`, and only over a row that can be picked.
@Suite struct ToteMenuHoldDragTests {
  typealias F = ToteMenuFixtures
  static let root = F.rootFrame
  /// A right click opens the menu with its top-left corner at the pointer
  /// (`ToteMenuLayout.rootFrame`). That corner is on the menu's edge, not
  /// inside it.
  static let corner = CGPoint(x: root.minX, y: root.maxY)

  static func on(_ row: Int, dx: CGFloat = 0, dy: CGFloat = 0) -> CGPoint {
    let center = F.center(of: row, in: root)
    return CGPoint(x: center.x + dx, y: center.y + dy)
  }

  static func shifted(_ point: CGPoint, _ dx: CGFloat, _ dy: CGFloat) -> CGPoint {
    CGPoint(x: point.x + dx, y: point.y + dy)
  }

  struct Row: Sendable, CustomTestStringConvertible {
    let name: String
    /// Where the opening press went down.
    var press: CGPoint = corner
    /// The button stayed down for `holdToPick` (the hold timer ran out).
    var held = false
    /// Drag events while the button is down.
    var drags: [CGPoint] = []
    let release: CGPoint
    var outcome: ToteMenuOutcome<String> = .none
    /// The lit rows after the release (when the menu stays open).
    var end: [Int?]? = nil
    var testDescription: String { name }
  }

  static let rows: [Row] = [
    Row(name: "A quick click only opens the menu", release: corner),
    Row(
      name: "A quick click with a small wobble picks nothing",
      drags: [shifted(corner, 2, -3)], release: shifted(corner, 3, -3)),
    Row(
      name: "A quick click over a row picks nothing", press: on(4), drags: [on(4, dx: 2)],
      release: on(4, dx: 3), end: [4]),
    Row(
      name: "Held, the release over a row picks it", press: on(4), held: true,
      release: on(4, dx: 1), outcome: .pick("pin")),
    Row(name: "Held, a release off every row picks nothing", held: true, release: corner),
    Row(
      name: "Held, a release on the padding picks nothing", held: true,
      release: shifted(corner, 3, -2)),
    Row(
      name: "Dragged onto a row, the release picks it", drags: [on(4), on(6)], release: on(6),
      outcome: .pick("fav")),
    Row(
      name: "Dragged, the release is checked where it lands", drags: [on(4)], release: on(6),
      outcome: .pick("fav")),
    Row(
      name: "Moved more than 5 pt with no drag event, over a row: picks", release: on(0),
      outcome: .pick("send")),
    Row(
      name: "Dragged onto a disabled row picks nothing", drags: [on(5)], release: on(5),
      end: [nil]),
    Row(
      name: "Dragged onto a separator picks nothing", drags: [on(3)], release: on(3), end: [nil]),
    Row(
      name: "A row lit by the drag, then a release on the padding, picks nothing",
      drags: [on(4)], release: shifted(corner, 50, -2), end: [4]),
    Row(
      name: "Dragged onto a submenu row opens it at once", drags: [on(8)], release: on(8),
      end: [8, nil]),
    Row(
      name: "Dragged out of the menu, the release closes it", drags: [on(4)],
      release: CGPoint(x: 900, y: 100), outcome: .close),
    Row(
      name: "Dragged away and back to the press point closes it", drags: [on(4)],
      release: corner, outcome: .close),
    Row(
      name: "Exactly 5 pt is still a wobble", press: on(4), drags: [on(4, dx: 5)],
      release: on(4, dx: 5), end: [4]),
    Row(
      name: "Just over 5 pt counts as a drag", press: on(4), drags: [on(4, dx: 5.1)],
      release: on(4, dx: 5.1), outcome: .pick("pin")),
  ]

  @Test(arguments: rows)
  func theOpeningRelease(row: Row) {
    var menu = ToteMenuState(menu: F.menu)
    menu.setFrames([Self.root])
    _ = menu.beginOpeningPress(at: row.press)
    if row.held { _ = menu.openingPressHeld() }
    for point in row.drags { _ = menu.pointerMoved(to: point) }
    let step = menu.pointerUp(at: row.release)
    #expect(step.outcome == row.outcome)
    if let end = row.end { #expect(menu.highlights == end) }
    #expect(step.pressTimer == .cancel)
  }

  /// The hold timer starts with the opening press, and stops when the
  /// button goes up first.
  @Test func theOpeningPressStartsTheHoldTimer() {
    var menu = ToteMenuState(menu: F.menu)
    menu.setFrames([Self.root])
    let step = menu.beginOpeningPress(at: Self.corner)
    #expect(step.pressTimer == .start(ToteMenuTiming.holdToPick))
    #expect(step.outcome == .none)
    #expect(ToteMenuTiming.holdToPick == .milliseconds(300))
    #expect(ToteMenuMetrics.dragToPick == 5)
  }

  /// The hold timer running out after the button went up changes nothing:
  /// the next click is a plain click.
  @Test func aLateHoldTimerDoesNotArmTheNextRelease() {
    var menu = ToteMenuState(menu: F.menu)
    menu.setFrames([Self.root])
    _ = menu.beginOpeningPress(at: Self.on(4))
    _ = menu.pointerUp(at: Self.on(4))
    _ = menu.openingPressHeld()
    #expect(menu.pointerUp(at: Self.on(4)).outcome == .none)
  }

  /// R7 review finding 2 (P2): the opening press's release was lost (it
  /// went to another app). The next press is a new click: its release,
  /// after a long move off the menu, is not taken as the old press's drag
  /// out of the menu, so the menu stays open.
  @Test func aReleaseOffTheMenuAfterALostOpeningPressKeepsItOpen() {
    var menu = ToteMenuState(menu: F.menu)
    menu.setFrames([Self.root])
    _ = menu.beginOpeningPress(at: Self.corner)
    _ = menu.openingPressHeld()
    let down = menu.pointerDown(at: Self.on(4))
    #expect(down.outcome == .none)
    #expect(down.pressTimer == .cancel)
    _ = menu.pointerMoved(to: CGPoint(x: 900, y: 100))
    let up = menu.pointerUp(at: CGPoint(x: 900, y: 100))
    #expect(up.outcome == .none)
    #expect(menu.pointerUp(at: Self.on(4)).outcome == .none)
  }

  /// After a quick click the menu stays open and works as before (R4a): a
  /// click on a row picks it.
  @Test func afterAQuickClickTheNextClickPicks() {
    var menu = ToteMenuState(menu: F.menu)
    menu.setFrames([Self.root])
    _ = menu.beginOpeningPress(at: Self.corner)
    #expect(menu.pointerUp(at: Self.corner).outcome == .none)
    // A second release with no press in the menu picks nothing.
    #expect(menu.pointerUp(at: Self.on(4)).outcome == .none)
    _ = menu.pointerDown(at: Self.on(6))
    #expect(menu.pointerUp(at: Self.on(6)).outcome == .pick("fav"))
  }

  /// Held into a submenu: the hover delay opens it, and the release on its
  /// row picks.
  @Test func heldIntoASubmenuTheReleasePicksThere() {
    let sub = Self.submenu(of: 8, items: F.categories)
    var menu = ToteMenuState(menu: F.menu)
    menu.setFrames([Self.root])
    _ = menu.beginOpeningPress(at: Self.corner)
    let step = menu.pointerMoved(to: Self.on(8))
    #expect(step.timer == .start(ToteMenuTiming.submenuDelay))
    _ = menu.hoverDelayElapsed()
    #expect(menu.highlights == [8, nil])
    menu.setFrames([Self.root, sub])
    let replies = F.center(of: 1, in: sub, items: F.categories)
    _ = menu.pointerMoved(to: replies)
    #expect(menu.pointerUp(at: replies).outcome == .pick("c2"))
  }

  /// The diagonal rule holds while the button is down: on the way from
  /// Categories to its submenu across Delete, the submenu stays open.
  @Test func theDiagonalRuleAppliesWhileHeld() {
    let sub = Self.submenu(of: 8, items: F.categories)
    var menu = ToteMenuState(menu: F.menu)
    menu.setFrames([Self.root])
    _ = menu.beginOpeningPress(at: Self.corner)
    _ = menu.pointerMoved(to: F.center(of: 8, in: Self.root, x: Self.root.maxX - 40))
    _ = menu.hoverDelayElapsed()
    menu.setFrames([Self.root, sub])
    let onDelete = CGPoint(x: Self.root.maxX - 15, y: Self.on(10).y)
    let step = menu.pointerMoved(to: onDelete)
    #expect(step.timer == .start(ToteMenuTiming.diagonalGrace))
    #expect(menu.highlights == [8, nil])
    let brand = F.center(of: 0, in: sub, items: F.categories)
    _ = menu.pointerMoved(to: brand)
    #expect(menu.pointerUp(at: brand).outcome == .pick("c1"))
  }

  /// A press inside the menu while the opening press seems still down (its
  /// release was lost) starts a plain click: the old press is over.
  @Test func aNewPressEndsALostOpeningPress() {
    var menu = ToteMenuState(menu: F.menu)
    menu.setFrames([Self.root])
    _ = menu.beginOpeningPress(at: Self.corner)
    _ = menu.openingPressHeld()
    let step = menu.pointerDown(at: Self.on(4))
    #expect(step.pressTimer == .cancel)
    #expect(menu.pointerUp(at: Self.on(6)).outcome == .pick("fav"))
  }

  static func submenu(of row: Int, items: [ToteMenuItem<String>]) -> CGRect {
    let rowRect = ToteMenuLayout.rowFrames(F.menu.items.map(\.rowKind), in: root)[row]
    let height = ToteMenuMetrics.height(of: items.map(\.rowKind))
    return CGRect(
      x: root.maxX - ToteMenuMetrics.submenuOverlap,
      y: rowRect.maxY + ToteMenuMetrics.padding - height, width: 160, height: height)
  }
}
