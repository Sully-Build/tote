import Foundation

/// The host's look for the notch (DESIGN.md decision 25): a pure black
/// panel, plus the host's accent colour, font and corner radius, sent in
/// `settings.theme`. Every field the host leaves out keeps Tote's own value.
///
/// A plain value in ToteCore, so the shelf model holds it and the views only
/// draw it. The views never read the system accent colour: it changes with
/// the user's setting, so it would also change every snapshot.
public struct HostTheme: Sendable, Hashable {
  public var accent: ShelfColor
  /// The family name of an installed font; `nil` is the system font. The
  /// view falls back to the system font when the family is not installed.
  public var fontFamily: String?
  /// Corner radius of the cards, in points.
  public var cornerRadius: Double

  public init(accent: ShelfColor, fontFamily: String?, cornerRadius: Double) {
    self.accent = accent
    self.fontFamily = fontFamily
    self.cornerRadius = cornerRadius
  }

  /// Tote's own look: the blue S10 drew, the system font, 16 pt cards.
  public static let tote = HostTheme(
    accent: ShelfColor(red: 0.26, green: 0.56, blue: 1), fontFamily: nil, cornerRadius: 16)

  /// The host's theme over Tote's. A field that breaks a rule in
  /// `SettingsCheck` (which the session runs first) keeps Tote's value, so
  /// a caller that skips the check still gets a sane look.
  public init(_ theme: ToteProtocol.Theme?) {
    self = .tote
    guard let theme else { return }
    if let accent = theme.accent.flatMap(Self.accent(from:)) { self.accent = accent }
    if let family = theme.fontFamily, Self.fontFamilyIsValid(family) { fontFamily = family }
    if let radius = theme.cornerRadius, Self.cornerRadiusRange.contains(radius) {
      cornerRadius = Double(radius)
    }
  }

  // MARK: contrast guard

  /// The colour of text on the accent (the "Got it" label): white while
  /// white on the accent reaches 3:1 (WCAG large-text contrast), else
  /// black. A pale host accent (yellow, white) would hide a white label.
  public var onAccent: ShelfColor {
    let white = ShelfColor(red: 1, green: 1, blue: 1)
    let contrast = 1.05 / (Self.luminance(of: accent) + 0.05)
    return contrast >= 3 ? white : ShelfColor(red: 0, green: 0, blue: 0)
  }

  /// The colour of the selection outline and the notice icon, drawn on the
  /// black panel: the accent while it reaches 3:1 against black, else
  /// Tote's blue. A dark host accent would hide which card Enter pastes.
  public var outline: ShelfColor {
    let contrast = (Self.luminance(of: accent) + 0.05) / 0.05
    return contrast >= 3 ? accent : Self.tote.accent
  }

  /// WCAG 2 relative luminance of an sRGB colour, 0 (black) to 1 (white).
  static func luminance(of color: ShelfColor) -> Double {
    func linear(_ channel: Double) -> Double {
      channel <= 0.04045 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4)
    }
    return 0.2126 * linear(color.red) + 0.7152 * linear(color.green)
      + 0.0722 * linear(color.blue)
  }

  /// Large enough for round-looking cards, small enough that a 172 pt card
  /// keeps straight edges.
  public static let cornerRadiusRange = 0...32
  public static let fontFamilyMaxLength = 100

  /// `#rrggbb` only: one form, so the host's colour cannot be read two
  /// ways, and opaque, so the outline never fades into the black panel.
  static func accent(from text: String) -> ShelfColor? {
    guard text.utf8.count == 7, text.first == "#",
      text.dropFirst().allSatisfy({ $0.isASCII && $0.isHexDigit })
    else { return nil }
    return ShelfColor(hex: text)
  }

  static func fontFamilyIsValid(_ family: String) -> Bool {
    family.count <= fontFamilyMaxLength
      && !family.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
  }
}

extension SettingsCheck {
  /// The theme limits the schema states in words. Texts name the field and
  /// the rule, never the value (AGENTS.md rule 7).
  static func themeProblem(in settings: ToteProtocol.Settings) -> String? {
    guard let theme = settings.theme else { return nil }
    if let accent = theme.accent, HostTheme.accent(from: accent) == nil {
      return "$.settings.theme.accent: must be #rrggbb"
    }
    if let family = theme.fontFamily, !HostTheme.fontFamilyIsValid(family) {
      return
        "$.settings.theme.fontFamily: must have text, at most \(HostTheme.fontFamilyMaxLength) characters"
    }
    if let radius = theme.cornerRadius, !HostTheme.cornerRadiusRange.contains(radius) {
      return "$.settings.theme.cornerRadius: must be from 0 to 32"
    }
    return nil
  }
}
