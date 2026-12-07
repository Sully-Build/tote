import AppKit
import ToteCore

extension ScreenInfo {
  /// Copies what the notch needs out of a real `NSScreen`. Not covered by
  /// unit tests (no test touches the real screen); the manual checklist in
  /// the S9 notes covers it on hardware.
  @MainActor init(_ screen: NSScreen) {
    let number =
      (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?
      .uint32Value ?? 0
    self.init(
      id: ScreenID(number),
      key: Self.stableKey(for: number, fallback: screen.localizedName),
      frame: screen.frame,
      safeAreaTop: screen.safeAreaInsets.top,
      auxiliaryTopLeftWidth: screen.auxiliaryTopLeftArea?.width,
      auxiliaryTopRightWidth: screen.auxiliaryTopRightArea?.width)
  }

  /// The display UUID survives reconnects and reboots, unlike the display
  /// number, so a per-screen setting sticks to the same monitor.
  private static func stableKey(for display: UInt32, fallback: String) -> String {
    guard let uuid = CGDisplayCreateUUIDFromDisplayID(display)?.takeRetainedValue(),
      let text = CFUUIDCreateString(nil, uuid)
    else { return fallback }
    return text as String
  }
}
