import CoreGraphics
import Testing

@testable import ToteCore

/// The menu and the pointer (item R4a): hover lights a row, a submenu row
/// opens its submenu to the side after a short intent delay, a pointer
/// moving diagonally toward an open submenu does not close it, and a click
/// picks. Screen points in AppKit coordinates (y up).
@Suite struct ToteMenuPointerTests {
  typealias F = ToteMenuFixtures
  let root = F.rootFrame

  /// The submenu of `row`, laid out to the right (or left) of the root.
  func submenuFrame(of row: Int, items: [ToteMenuItem<String>], side: ToteMenuSide = .right)
    -> CGRect
  {
    let rowRect = ToteMenuLayout.rowFrames(F.menu.items.map(\.rowKind), in: root)[row]
    let height = ToteMenuMetrics.height(of: items.map(\.rowKind))
    let top = rowRect.maxY + ToteMenuMetrics.padding
    let x =
      side == .right
      ? root.maxX - ToteMenuMetrics.submenuOverlap
      : root.minX - 160 + ToteMenuMetrics.submenuOverlap
    return CGRect(x: x, y: top - height, width: 160, height: height)
  }

  func state(_ highlights: [Int?], frames: [CGRect]? = nil) -> ToteMenuState<String> {
    var state = ToteMenuState(menu: F.menu, highlights: highlights)
    state.setFrames(frames ?? [root])
    return state
  }

  @Test func hoverLightsAnItemAtOnce() {
    var menu = state([nil])
    let step = menu.pointerMoved(to: F.center(of: 4, in: root))
    #expect(menu.highlights == [4])
    #expect(step.timer == nil)
  }

  @Test func hoverOnASeparatorOrADisabledItemLightsNothing() {
    var menu = state([4])
    _ = menu.pointerMoved(to: F.center(of: 5, in: root))
    #expect(menu.highlights == [nil])
    _ = menu.pointerMoved(to: F.center(of: 4, in: root))
    _ = menu.pointerMoved(to: F.center(of: 3, in: root))
    #expect(menu.highlights == [nil])
  }

  /// The intent delay: the submenu opens only when the pointer rests on
  /// its row, not when it passes over it.
  @Test func aSubmenuOpensAfterTheIntentDelay() {
    var menu = state([nil])
    let step = menu.pointerMoved(to: F.center(of: 2, in: root))
    #expect(menu.highlights == [2])
    #expect(step.timer == .start(ToteMenuTiming.submenuDelay))
    #expect(menu.hoverDelayElapsed().outcome == .none)
    // Opened by the pointer: nothing lit inside yet.
    #expect(menu.highlights == [2, nil])
  }

  @Test func passingOverASubmenuRowDoesNotOpenIt() {
    var menu = state([nil])
    _ = menu.pointerMoved(to: F.center(of: 2, in: root))
    let step = menu.pointerMoved(to: F.center(of: 4, in: root))
    #expect(step.timer == .cancel)
    _ = menu.hoverDelayElapsed()
    #expect(menu.highlights == [4])
  }

  /// The diagonal rule: from the Categories row, the pointer moves down
  /// and right toward the open submenu and crosses the Delete row on the
  /// way. The submenu stays open; inside it, its own row lights.
  @Test func aDiagonalMoveTowardTheSubmenuKeepsItOpen() {
    let sub = submenuFrame(of: 8, items: F.categories)
    var menu = state([8, nil], frames: [root, sub])
    _ = menu.pointerMoved(to: F.center(of: 8, in: root, x: root.maxX - 40))
    let onDelete = CGPoint(x: root.maxX - 15, y: F.center(of: 10, in: root).y)
    let step = menu.pointerMoved(to: onDelete)
    #expect(menu.highlights == [8, nil])
    #expect(step.timer == .start(ToteMenuTiming.diagonalGrace))
    _ = menu.pointerMoved(to: F.center(of: 1, in: sub, items: F.categories))
    #expect(menu.highlights == [8, 1])
    // The grace timer ends with the pointer in the submenu: it stays.
    _ = menu.hoverDelayElapsed()
    #expect(menu.highlights == [8, 1])
  }

  /// A pointer that stops on the way gives up the submenu when the grace
  /// time ends.
  @Test func aPointerThatStopsOnTheWayClosesTheSubmenuAfterTheGrace() {
    let sub = submenuFrame(of: 8, items: F.categories)
    var menu = state([8, nil], frames: [root, sub])
    _ = menu.pointerMoved(to: F.center(of: 8, in: root, x: root.maxX - 40))
    _ = menu.pointerMoved(to: CGPoint(x: root.maxX - 15, y: F.center(of: 10, in: root).y))
    _ = menu.hoverDelayElapsed()
    #expect(menu.highlights == [10])
  }

  /// Straight down (away from the submenu): the next row lights at once
  /// and the submenu closes.
  @Test func aMoveAwayFromTheSubmenuClosesItAtOnce() {
    let sub = submenuFrame(of: 2, items: F.pasteAs)
    var menu = state([2, nil], frames: [root, sub])
    _ = menu.pointerMoved(to: F.center(of: 2, in: root, x: root.minX + 30))
    let step = menu.pointerMoved(to: F.center(of: 4, in: root, x: root.minX + 30))
    #expect(menu.highlights == [4])
    #expect(step.timer != .start(ToteMenuTiming.diagonalGrace))
  }

  /// The same rule with the submenu flipped to the left of the menu.
  @Test func theDiagonalRuleWorksForASubmenuOnTheLeft() {
    let sub = submenuFrame(of: 8, items: F.categories, side: .left)
    var menu = state([8, nil], frames: [root, sub])
    _ = menu.pointerMoved(to: F.center(of: 8, in: root, x: root.minX + 40))
    _ = menu.pointerMoved(to: CGPoint(x: root.minX + 15, y: F.center(of: 10, in: root).y))
    #expect(menu.highlights == [8, nil])
    // Toward the right instead: away from it, so Delete lights at once.
    var other = state([8, nil], frames: [root, sub])
    _ = other.pointerMoved(to: F.center(of: 8, in: root, x: root.minX + 40))
    _ = other.pointerMoved(to: CGPoint(x: root.minX + 80, y: F.center(of: 10, in: root).y))
    #expect(other.highlights == [10])
  }

  @Test func backOnTheParentRowTheSubmenuStays() {
    let sub = submenuFrame(of: 8, items: F.categories)
    var menu = state([8, 1], frames: [root, sub])
    _ = menu.pointerMoved(to: F.center(of: 8, in: root))
    #expect(menu.highlights == [8, 1])
  }

  @Test func leavingEveryMenuChangesNothing() {
    var menu = state([4])
    _ = menu.pointerMoved(to: CGPoint(x: 900, y: 100))
    #expect(menu.highlights == [4])
  }

  // MARK: clicks

  /// A click in the menu: the press and the release.
  func click(_ menu: inout ToteMenuState<String>, at point: CGPoint) -> ToteMenuOutcome<String> {
    _ = menu.pointerDown(at: point)
    return menu.pointerUp(at: point).outcome
  }

  /// The click that opened the menu (a Control-click is a left click) ends
  /// with its own release, maybe after the pointer slid onto a row. That
  /// release never picks: only a release whose press came while the menu
  /// was open does.
  @Test func theOpeningClicksReleaseNeverPicks() {
    var menu = state([nil])
    let send = F.center(of: 0, in: root)
    _ = menu.pointerMoved(to: send)
    #expect(menu.pointerUp(at: send).outcome == .none)
    #expect(menu.highlights == [0])
    // A second release with no new press picks nothing either.
    #expect(menu.pointerUp(at: send).outcome == .none)
    #expect(click(&menu, at: send) == .pick("send"))
  }

  /// Press on one row, slide, release on another: the release picks, as a
  /// macOS menu does.
  @Test func aPressInTheMenuThenAReleaseOnAnotherRowPicksThatRow() {
    var menu = state([nil])
    _ = menu.pointerDown(at: F.center(of: 4, in: root))
    #expect(menu.pointerUp(at: F.center(of: 6, in: root)).outcome == .pick("fav"))
  }

  /// A press outside closes the menu; its release finds no press to end.
  @Test func aPressOutsideDoesNotArmARelease() {
    var menu = state([nil])
    _ = menu.pointerDown(at: CGPoint(x: 900, y: 100))
    #expect(menu.pointerUp(at: F.center(of: 4, in: root)).outcome == .none)
  }

  @Test func aClickOnAnItemPicksIt() {
    var menu = state([nil])
    #expect(click(&menu, at: F.center(of: 6, in: root)) == .pick("fav"))
  }

  @Test func aClickOnASeparatorOrADisabledItemDoesNothing() {
    var menu = state([nil])
    #expect(click(&menu, at: F.center(of: 3, in: root)) == .none)
    #expect(click(&menu, at: F.center(of: 5, in: root)) == .none)
  }

  @Test func aClickOnASubmenuRowOpensItAtOnce() {
    var menu = state([nil])
    #expect(click(&menu, at: F.center(of: 8, in: root)) == .none)
    #expect(menu.highlights == [8, nil])
  }

  @Test func aClickInASubmenuPicksItsItem() {
    let sub = submenuFrame(of: 8, items: F.categories)
    var menu = state([8, nil], frames: [root, sub])
    #expect(click(&menu, at: F.center(of: 1, in: sub, items: F.categories)) == .pick("c2"))
  }

  @Test func aPressOutsideEveryMenuClosesIt() {
    var menu = state([4])
    #expect(menu.pointerDown(at: CGPoint(x: 900, y: 100)).outcome == .close)
    #expect(menu.pointerDown(at: F.center(of: 4, in: root)).outcome == .none)
  }

  /// VoiceOver presses a row without a pointer.
  @Test func pressingARowWorksLikeAClick() {
    var menu = state([nil])
    #expect(menu.activate(level: 0, row: 4).outcome == .pick("pin"))
    #expect(menu.activate(level: 0, row: 5).outcome == .none)
    #expect(menu.activate(level: 0, row: 2).outcome == .none)
    #expect(menu.highlights == [2, nil])
    #expect(menu.activate(level: 1, row: 0).outcome == .pick("plain"))
  }
}
