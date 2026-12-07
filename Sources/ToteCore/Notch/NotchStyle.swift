/// The per-screen setting the user picks (DESIGN.md decision 24: "notch per
/// screen (notch / pill / off)"). Kept separate from `NotchStyle` because a
/// setting can ask for something the screen cannot show.
public enum ScreenMode: String, Sendable, CaseIterable {
  case notch
  case pill
  case off
}

/// The per-screen settings, keyed by `ScreenInfo.key`. A screen with no
/// entry uses its default: the notch where there is one, else the pill.
///
/// The host sends these through the settings message once S1's protocol
/// carries them; until then the helper uses the defaults.
public struct NotchScreenSettings: Equatable, Sendable {
  public var modes: [String: ScreenMode]

  public init(modes: [String: ScreenMode] = [:]) {
    self.modes = modes
  }

  public func mode(for screen: ScreenInfo) -> ScreenMode? {
    modes[screen.key]
  }
}

/// How Tote shows on one screen.
public enum NotchStyle: Equatable, Sendable {
  /// Grows out of the camera housing; top corners flare into the menu bar.
  case notch
  /// A floating capsule at the top middle, for screens without a notch or
  /// when the user picks it.
  case pill

  /// The style for `screen` under the user's `mode`, or `nil` when Tote is
  /// off on that screen.
  ///
  /// "notch" on a screen without a camera housing gives the pill: drawing a
  /// fake notch there would cover the middle of the menu bar with a shape
  /// that matches nothing.
  public static func resolve(for screen: ScreenInfo, mode: ScreenMode?) -> NotchStyle? {
    let hasNotch = screen.notchSize != nil
    switch mode {
    case .off:
      return nil
    case .pill:
      return .pill
    case .notch, nil:
      return hasNotch ? .notch : .pill
    }
  }
}
