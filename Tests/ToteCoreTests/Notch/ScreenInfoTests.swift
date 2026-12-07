import CoreGraphics
import Testing

@testable import ToteCore

@Suite struct ScreenInfoTests {
  @Test func notchSizeComesFromTheSafeAreaAndTheClearAreasBesideIt() {
    #expect(ScreenFixtures.macBookPro14.notchSize == CGSize(width: 184, height: 32))
  }

  @Test(arguments: [
    // (safe area top, left clear width, right clear width)
    (CGFloat(0), CGFloat?.none, CGFloat?.none),  // external display
    (CGFloat(0), CGFloat?(664), CGFloat?(664)),  // clear areas but no inset
    (CGFloat(32), CGFloat?.none, CGFloat?(664)),  // inset but no left area
    (CGFloat(32), CGFloat?(664), CGFloat?.none),  // inset but no right area
    (CGFloat(24), CGFloat?(756), CGFloat?(756)),  // areas leave no width
  ])
  func screensWithoutACameraHousingHaveNoNotch(
    top: CGFloat, left: CGFloat?, right: CGFloat?
  ) {
    let screen = ScreenInfo(
      id: ScreenID(9), key: "X",
      frame: CGRect(x: 0, y: 0, width: 1512, height: 982),
      safeAreaTop: top, auxiliaryTopLeftWidth: left, auxiliaryTopRightWidth: right)
    #expect(screen.notchSize == nil)
  }
}
