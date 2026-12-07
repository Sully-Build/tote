import CoreGraphics

/// Identifies a display while it is connected (`CGDirectDisplayID`). It can
/// change when a display reconnects, so settings use `ScreenInfo.key`.
public struct ScreenID: Hashable, Sendable, CustomStringConvertible {
  public let rawValue: UInt32

  public init(_ rawValue: UInt32) {
    self.rawValue = rawValue
  }

  public var description: String { "screen-\(rawValue)" }
}

/// What the notch code needs to know about one display, copied out of
/// `NSScreen` so the geometry can be tested without real hardware.
///
/// All rects use AppKit screen coordinates: origin at the bottom left of
/// the main display, y grows upward.
public struct ScreenInfo: Equatable, Sendable {
  public var id: ScreenID
  /// Stable across reconnects and reboots (the display UUID). Per-screen
  /// settings are keyed by it, so a setting is not lost when the display id
  /// changes.
  public var key: String
  public var frame: CGRect
  /// `NSScreen.safeAreaInsets.top`. Zero on displays without a camera
  /// housing.
  public var safeAreaTop: CGFloat
  /// Width of `NSScreen.auxiliaryTopLeftArea`, the clear menu bar strip left
  /// of the camera housing. `nil` on displays without one.
  public var auxiliaryTopLeftWidth: CGFloat?
  /// Width of `NSScreen.auxiliaryTopRightArea`. `nil` on displays without
  /// a camera housing.
  public var auxiliaryTopRightWidth: CGFloat?

  public init(
    id: ScreenID,
    key: String,
    frame: CGRect,
    safeAreaTop: CGFloat,
    auxiliaryTopLeftWidth: CGFloat?,
    auxiliaryTopRightWidth: CGFloat?
  ) {
    self.id = id
    self.key = key
    self.frame = frame
    self.safeAreaTop = safeAreaTop
    self.auxiliaryTopLeftWidth = auxiliaryTopLeftWidth
    self.auxiliaryTopRightWidth = auxiliaryTopRightWidth
  }

  /// Size of the camera housing, or `nil` when the display has none.
  ///
  /// The width is what the two clear areas leave over, not a constant, so
  /// the shape matches every notch size Apple ships. All three values must
  /// be present and positive: a display with a top inset but no clear areas
  /// (or the reverse) gets the pill, not a notch drawn in the wrong place.
  public var notchSize: CGSize? {
    guard safeAreaTop > 0,
      let left = auxiliaryTopLeftWidth,
      let right = auxiliaryTopRightWidth
    else { return nil }
    let width = frame.width - left - right
    guard width > 0 else { return nil }
    return CGSize(width: width, height: safeAreaTop)
  }
}
