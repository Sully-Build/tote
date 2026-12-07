import CoreGraphics
import Testing

@testable import ToteCore

/// The two sizes of the open notch (DESIGN.md decision 19, BUILD_PLAN S12):
/// the shelf and the taller expanded view. Expected rects are worked out by
/// hand from the fixture numbers, not with the formula under test.
@Suite struct NotchExpandedGeometryTests {
  // 14-inch MacBook Pro, 1512 x 982. Open shelf body: x 378..1134, y 682..982.
  let notch = NotchGeometry.make(for: ScreenFixtures.macBookPro14, style: .notch)
  // 27-inch external at x 1512, 2560 x 1440. Open pill body: x 2152..3432.
  let pill = NotchGeometry.make(for: ScreenFixtures.external27, style: .pill)

  @Test func expandedIsAsWideAsTheShelfAnd560High() {
    // 982 x 0.7 = 687, more than 560, so 560. Top stays at 982.
    let expanded = notch.outline(for: .open, size: .expanded)
    #expect(expanded.body == CGRect(x: 378, y: 422, width: 756, height: 560))
    #expect(expanded.flare == 14)
    #expect(expanded.topCornerRadius == 0)
    #expect(expanded.bottomCornerRadius == 24)
  }

  @Test func theShelfSizeIsTheS9OpenShape() {
    #expect(notch.outline(for: .open, size: .shelf) == notch.outline(for: .open))
    #expect(notch.outline(for: .open, size: .shelf).body.height == 300)
  }

  /// Only the open shape has two sizes; closed and peek look the same.
  @Test(arguments: [NotchPhase.closed, .peek])
  func closedAndPeekIgnoreTheSize(phase: NotchPhase) {
    #expect(notch.outline(for: phase, size: .expanded) == notch.outline(for: phase))
  }

  @Test func theWindowHoldsTheExpandedShapeSoItNeverResizes() {
    // 756 + 2 x 14 = 784 wide, from the top (982) down 560.
    #expect(notch.windowFrame == CGRect(x: 364, y: 422, width: 784, height: 560))
    #expect(pill.windowFrame == CGRect(x: 2152, y: 878, width: 1280, height: 562))
  }

  /// The view lays out in the canvas of its size. The shelf canvas is the
  /// S9 / S10 window, so the shelf draws exactly as before.
  @Test func eachSizeHasItsOwnCanvasAnchoredAtTheTop() {
    #expect(notch.canvas(for: .shelf) == CGRect(x: 364, y: 682, width: 784, height: 300))
    #expect(notch.canvas(for: .expanded) == notch.windowFrame)
    #expect(pill.canvas(for: .shelf) == CGRect(x: 2152, y: 1138, width: 1280, height: 302))
    #expect(pill.canvas(for: .expanded) == pill.windowFrame)
  }

  @Test func expandedPillKeepsAllCornersRound() {
    let expanded = pill.outline(for: .open, size: .expanded)
    #expect(expanded.body == CGRect(x: 2152, y: 878, width: 1280, height: 560))
    #expect(expanded.topCornerRadius == 24)
    #expect(expanded.bottomCornerRadius == 24)
  }

  @Test(arguments: [
    // (screen height, expanded height)
    (CGFloat(768), CGFloat(538)),  // 768 x 0.7 = 537.6, under 560
    (CGFloat(400), CGFloat(300)),  // 280 would be shorter than the shelf
    (CGFloat(1440), CGFloat(560)),
  ])
  func expandedHeightFitsSmallScreensButIsNeverShorterThanTheShelf(
    screenHeight: CGFloat, expandedHeight: CGFloat
  ) {
    let screen = ScreenInfo(
      id: ScreenID(3), key: "SMALL", frame: CGRect(x: 0, y: 0, width: 1024, height: screenHeight),
      safeAreaTop: 0, auxiliaryTopLeftWidth: nil, auxiliaryTopRightWidth: nil)
    let geometry = NotchGeometry.make(for: screen, style: .pill)
    #expect(geometry.outline(for: .open, size: .expanded).body.height == expandedHeight)
  }

  @Test(arguments: [
    // (point, in the shelf, in the expanded view)
    (CGPoint(x: 500, y: 800), true, true),  // in the shelf
    (CGPoint(x: 500, y: 500), false, true),  // below the shelf, in the grid
    (CGPoint(x: 500, y: 400), false, false),  // below both
    (CGPoint(x: 370, y: 500), false, false),  // beside both
  ])
  func hitTestUsesTheBodyOfTheSize(point: CGPoint, shelf: Bool, expanded: Bool) {
    #expect(notch.contains(point, in: .open, size: .shelf) == shelf)
    #expect(notch.contains(point, in: .open, size: .expanded) == expanded)
  }
}

/// Points on the 14-inch fixture. Shelf body y 682..982; expanded y 422..982.
private enum At {
  static let onNotch = CGPoint(x: 700, y: 970)
  static let inShelf = CGPoint(x: 500, y: 800)
  static let inGridOnly = CGPoint(x: 500, y: 500)
  static let farAway = CGPoint(x: 100, y: 100)
}

@Suite struct NotchExpandedInteractionTests {
  func openNotch(pointer: CGPoint = At.inShelf) -> NotchInteraction {
    var notch = NotchInteraction(
      geometry: .make(for: ScreenFixtures.macBookPro14, style: .notch))
    _ = notch.handle(.pointerMoved(pointer))
    _ = notch.handle(.openRequested)
    return notch
  }

  @Test func itOpensAsTheShelf() {
    let notch = openNotch()
    #expect(notch.size == .shelf)
  }

  @Test func theOpenNotchSwitchesToExpandedAndBack() {
    var notch = openNotch()
    #expect(notch.handle(.resizeRequested(.expanded)) == [])
    #expect(notch.size == .expanded)
    #expect(notch.phase == .open)
    #expect(notch.handle(.resizeRequested(.shelf)) == [])
    #expect(notch.size == .shelf)
  }

  @Test(arguments: [NotchPhase.closed, .peek])
  func aClosedOrPeekingNotchCannotExpand(phase: NotchPhase) {
    var notch = NotchInteraction(
      geometry: .make(for: ScreenFixtures.macBookPro14, style: .notch))
    _ = notch.handle(.pointerMoved(At.onNotch))
    if phase == .peek { _ = notch.handle(.hoverDelayElapsed) }
    #expect(notch.phase == phase)
    _ = notch.handle(.resizeRequested(.expanded))
    #expect(notch.size == .shelf)
  }

  @Test func theGridAreaIsInsideOnlyWhenExpanded() {
    var notch = openNotch()
    _ = notch.handle(.resizeRequested(.expanded))
    // Moving down into the grid is not leaving.
    #expect(notch.handle(.pointerMoved(At.inGridOnly)) == [])
    #expect(notch.pointerInside)
    // A click in the grid is a click inside.
    #expect(notch.handle(.pointerDown(At.inGridOnly)) == [])
    #expect(notch.phase == .open)
  }

  @Test func leavingTheExpandedViewClosesItAfterTheLeaveDelay() {
    var notch = openNotch()
    _ = notch.handle(.resizeRequested(.expanded))
    #expect(notch.handle(.pointerMoved(At.farAway)) == [.start(.leave, after: .milliseconds(400))])
    _ = notch.handle(.leaveDelayElapsed)
    #expect(notch.phase == .closed)
  }

  /// Like a phase change (S9), a size change re-reads where the pointer is
  /// and starts no timer: collapsing under a pointer resting in the grid
  /// does not start closing the notch by itself.
  @Test func collapsingUnderThePointerStartsNoTimer() {
    var notch = openNotch()
    _ = notch.handle(.resizeRequested(.expanded))
    _ = notch.handle(.pointerMoved(At.inGridOnly))
    #expect(notch.handle(.resizeRequested(.shelf)) == [])
    #expect(!notch.pointerInside)
  }

  @Test(arguments: [NotchEvent.escape, .pasted, .closeRequested, .pointerDown(At.farAway)])
  func closingGoesBackToTheShelfSizeForNextTime(event: NotchEvent) {
    var notch = openNotch()
    _ = notch.handle(.resizeRequested(.expanded))
    _ = notch.handle(event)
    #expect(notch.phase == .closed)
    #expect(notch.size == .shelf)
    _ = notch.handle(.openRequested)
    #expect(notch.size == .shelf)
  }

  /// The window is sized for the expanded view, so the open shelf has a
  /// clear strip of window under it. The panel must let clicks there reach
  /// the app below, so it takes the mouse only while the pointer is on the
  /// shape.
  @Test func theOpenShelfTakesTheMouseOnlyOverItsShape() {
    var notch = openNotch()
    #expect(notch.acceptsMouse)
    _ = notch.handle(.pointerMoved(At.inGridOnly))
    #expect(!notch.acceptsMouse)
    _ = notch.handle(.resizeRequested(.expanded))
    #expect(notch.acceptsMouse)
    _ = notch.handle(.pointerMoved(At.farAway))
    #expect(!notch.acceptsMouse)
  }
}

@MainActor @Suite struct NotchExpandedModelTests {
  let scheduler = FakeScheduler()
  let model: NotchModel
  let laptop = ScreenFixtures.macBookPro14
  let external = ScreenFixtures.external27

  init() {
    model = NotchModel(scheduler: scheduler)
    model.update(screens: [laptop, external], settings: NotchScreenSettings())
  }

  @Test func resizeChangesOnlyTheOpenScreen() {
    model.openFromShortcut(pointerAt: At.inShelf)
    model.resize(to: .expanded)
    #expect(model.size(on: laptop.id) == .expanded)
    #expect(model.size(on: external.id) == .shelf)
  }

  @Test func resizeWithNothingOpenDoesNothing() {
    model.resize(to: .expanded)
    #expect(model.size(on: laptop.id) == .shelf)
    #expect(model.size(on: ScreenID(404)) == .shelf)
  }
}

@Suite struct NotchResizeSpringTests {
  /// DESIGN.md section 3: "Resize: interactive spring (0.38, 0.8)".
  @Test func switchingSizesUsesTheResizeSpring() {
    #expect(
      NotchSpring.betweenSizes
        == NotchSpring(response: 0.38, dampingFraction: 0.8, interactive: true))
  }
}
