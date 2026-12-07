/// One notch window: which screen it is on and where its shape sits.
public struct NotchPlacement: Equatable, Sendable {
  public let screen: ScreenInfo
  public let geometry: NotchGeometry

  public init(screen: ScreenInfo, geometry: NotchGeometry) {
    self.screen = screen
    self.geometry = geometry
  }

  /// One placement per screen that is not set to off, in the order given.
  ///
  /// Called again on every screen change (display plugged in, resolution
  /// or arrangement changed), so stale frames never outlive the change.
  public static func all(
    for screens: [ScreenInfo], settings: NotchScreenSettings
  ) -> [NotchPlacement] {
    screens.compactMap { screen in
      guard let style = NotchStyle.resolve(for: screen, mode: settings.mode(for: screen)) else {
        return nil
      }
      return NotchPlacement(screen: screen, geometry: .make(for: screen, style: style))
    }
  }
}
