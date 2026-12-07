import CoreGraphics
import Testing

@testable import ToteCore

/// Expected rects are worked out by hand from the fixture numbers and the
/// sizes in `NotchMetrics`' doc comments, not recomputed with the formula.
@Suite struct NotchGeometryTests {
  // MARK: notch screen (14-inch MacBook Pro, 1512 x 982, notch 184 x 32)

  let notch = NotchGeometry.make(for: ScreenFixtures.macBookPro14, style: .notch)

  @Test func closedNotchCoversTheCameraHousingExactly() {
    #expect(notch.outline(for: .closed).body == CGRect(x: 664, y: 950, width: 184, height: 32))
  }

  @Test func hoverGrowsTheNotchAlittleAndKeepsItCentredAndAtTheTop() {
    // +12 wide (6 each side), +4 tall, top edge stays at the screen top.
    #expect(notch.outline(for: .peek).body == CGRect(x: 658, y: 946, width: 196, height: 36))
  }

  @Test func openNotchIsHalfTheScreenWideAnd300High() {
    // 1512 / 2 = 756 wide, centred on the notch (x 756), top at 982.
    #expect(notch.outline(for: .open).body == CGRect(x: 378, y: 682, width: 756, height: 300))
  }

  @Test func notchTopCornersFlareOutwardAndGrowWhenOpen() {
    #expect(notch.outline(for: .closed).flare == 6)
    #expect(notch.outline(for: .open).flare == 14)
    #expect(notch.outline(for: .open).topCornerRadius == 0)
    #expect(notch.outline(for: .open).bottomCornerRadius == 24)
  }

  @Test func windowHoldsTheOpenShapeWithItsFlares() {
    // 756 + 2 x 14 = 784 wide, from the screen top down 300. Since S12 the
    // window itself is sized for the expanded view (NotchExpandedTests);
    // the shelf lays out in this canvas.
    #expect(notch.canvas(for: .shelf) == CGRect(x: 364, y: 682, width: 784, height: 300))
  }

  @Test func localRectsUseTheWindowTopLeftAsOrigin() {
    #expect(
      notch.localRect(notch.outline(for: .closed).body)
        == CGRect(x: 300, y: 0, width: 184, height: 32))
    #expect(
      notch.localRect(notch.outline(for: .open).body)
        == CGRect(x: 14, y: 0, width: 756, height: 300))
  }

  @Test(arguments: [
    // (point, closed, peek, open)
    (CGPoint(x: 700, y: 960), true, true, true),  // on the notch
    (CGPoint(x: 700, y: 982), true, true, true),  // pointer pushed to the very top
    (CGPoint(x: 660, y: 960), false, true, true),  // beside it, in the hover growth
    (CGPoint(x: 700, y: 948), false, true, true),  // under it, in the hover growth
    (CGPoint(x: 400, y: 700), false, false, true),  // inside the open shelf only
    (CGPoint(x: 370, y: 700), false, false, false),  // in the flare, not the body
    (CGPoint(x: 700, y: 600), false, false, false),  // below the open shelf
  ])
  func hitTestUsesTheBodyOfEachPhase(point: CGPoint, closed: Bool, peek: Bool, open: Bool) {
    #expect(notch.contains(point, in: .closed) == closed)
    #expect(notch.contains(point, in: .peek) == peek)
    #expect(notch.contains(point, in: .open) == open)
  }

  // MARK: pill screen (27-inch external, 2560 x 1440 at x 1512)

  let pill = NotchGeometry.make(for: ScreenFixtures.external27, style: .pill)

  @Test func closedPillSitsAtTheTopMiddleOfItsOwnScreen() {
    // Middle of the screen is 1512 + 1280 = 2792; 160 x 20, 2 below the top.
    #expect(pill.outline(for: .closed).body == CGRect(x: 2712, y: 1418, width: 160, height: 20))
    #expect(pill.outline(for: .closed).flare == 0)
    #expect(pill.outline(for: .closed).topCornerRadius == 10)
    #expect(pill.outline(for: .closed).bottomCornerRadius == 10)
  }

  @Test func hoverGrowsThePillAlittle() {
    #expect(pill.outline(for: .peek).body == CGRect(x: 2706, y: 1414, width: 172, height: 24))
  }

  @Test func openPillIsHalfTheScreenWideWithAllCornersRound() {
    #expect(pill.outline(for: .open).body == CGRect(x: 2152, y: 1138, width: 1280, height: 300))
    #expect(pill.outline(for: .open).topCornerRadius == 24)
    #expect(pill.outline(for: .open).bottomCornerRadius == 24)
  }

  @Test func pillWindowReachesTheScreenTop() {
    #expect(pill.canvas(for: .shelf) == CGRect(x: 2152, y: 1138, width: 1280, height: 302))
  }

  @Test func pillOnANotchScreenSitsUnderTheHousingSoItCanBeSeen() {
    // Top at 982 - 32 (safe area) - 2 = 948; centred on 756.
    let geometry = NotchGeometry.make(for: ScreenFixtures.macBookPro14, style: .pill)
    #expect(geometry.outline(for: .closed).body == CGRect(x: 676, y: 928, width: 160, height: 20))
    #expect(geometry.windowFrame.maxY == 950)
  }

  // MARK: small screens

  @Test(arguments: [
    // (screen width, open width)
    (CGFloat(1024), CGFloat(640)),  // half is 512, under the 640 minimum
    (CGFloat(600), CGFloat(568)),  // the minimum does not fit; 16 margin each side
  ])
  func openWidthHasAMinimumButStaysOnScreen(screenWidth: CGFloat, openWidth: CGFloat) {
    let screen = ScreenInfo(
      id: ScreenID(3), key: "SMALL",
      frame: CGRect(x: 0, y: 0, width: screenWidth, height: 768),
      safeAreaTop: 0, auxiliaryTopLeftWidth: nil, auxiliaryTopRightWidth: nil)
    let geometry = NotchGeometry.make(for: screen, style: .pill)
    #expect(geometry.outline(for: .open).body.width == openWidth)
    #expect(geometry.outline(for: .open).body.midX == screenWidth / 2)
  }
}
