import CoreGraphics

@testable import ToteCore

/// Screens with the numbers real Macs report, so geometry tests check
/// against hardware values and not against the formula under test.
enum ScreenFixtures {
  /// 14-inch MacBook Pro at the default scaled resolution. macOS reports a
  /// 32 pt top safe area and 664 pt clear on each side of the camera
  /// housing, so the notch is 1512 - 664 - 664 = 184 pt wide.
  static let macBookPro14 = ScreenInfo(
    id: ScreenID(1),
    key: "BUILTIN-14",
    frame: CGRect(x: 0, y: 0, width: 1512, height: 982),
    safeAreaTop: 32,
    auxiliaryTopLeftWidth: 664,
    auxiliaryTopRightWidth: 664
  )

  /// 27-inch external display to the right of the laptop, no notch.
  static let external27 = ScreenInfo(
    id: ScreenID(2),
    key: "EXTERNAL-27",
    frame: CGRect(x: 1512, y: 0, width: 2560, height: 1440),
    safeAreaTop: 0,
    auxiliaryTopLeftWidth: nil,
    auxiliaryTopRightWidth: nil
  )
}
