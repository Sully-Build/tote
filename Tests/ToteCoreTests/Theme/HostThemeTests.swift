import Foundation
import Testing

@testable import ToteCore

/// The host's look (BUILD_PLAN S16, DESIGN.md decision 25): what each
/// theme field becomes, and the limits the helper checks before it takes a
/// theme.
@Suite struct HostThemeTests {
  typealias P = ToteProtocol

  @Test func noThemeIsTotesOwnLook() {
    #expect(HostTheme(nil) == .tote)
    #expect(HostTheme(P.Theme()) == .tote)
    #expect(HostTheme.tote.accent == ShelfColor(red: 0.26, green: 0.56, blue: 1))
    #expect(HostTheme.tote.fontFamily == nil)
    #expect(HostTheme.tote.cornerRadius == 16)
  }

  @Test func everyFieldTheHostSendsReplacesTotesValue() {
    let theme = HostTheme(P.Theme(accent: "#2A9d8f", fontFamily: "Avenir Next", cornerRadius: 6))
    #expect(theme.accent == ShelfColor(red: 42 / 255, green: 157 / 255, blue: 143 / 255))
    #expect(theme.fontFamily == "Avenir Next")
    #expect(theme.cornerRadius == 6)
  }

  @Test func aFieldTheHostLeavesOutKeepsTotesValue() {
    let theme = HostTheme(P.Theme(cornerRadius: 0))
    #expect(theme.accent == HostTheme.tote.accent)
    #expect(theme.fontFamily == nil)
    #expect(theme.cornerRadius == 0)
  }

  /// The session refuses these first; if one gets past (a caller that
  /// skips the check), the shelf still draws Tote's value rather than a
  /// black outline or a radius bigger than the card.
  @Test func aValueOutsideTheRulesFallsBackToTotesValue() {
    let theme = HostTheme(P.Theme(accent: "blue", fontFamily: "  ", cornerRadius: 400))
    #expect(theme == .tote)
  }

  // MARK: the limits

  struct Row: Sendable, CustomTestStringConvertible {
    let name: String
    let theme: P.Theme
    let problem: String?
    var testDescription: String { name }
  }

  static let accent = "$.settings.theme.accent: must be #rrggbb"
  static let radius = "$.settings.theme.cornerRadius: must be from 0 to 32"
  static let font = "$.settings.theme.fontFamily: must have text, at most 100 characters"

  static let rows: [Row] = [
    Row(name: "empty", theme: P.Theme(), problem: nil),
    Row(name: "lower case", theme: P.Theme(accent: "#3b82f6"), problem: nil),
    Row(name: "upper case", theme: P.Theme(accent: "#3B82F6"), problem: nil),
    Row(name: "no hash", theme: P.Theme(accent: "3b82f6"), problem: accent),
    Row(name: "short form", theme: P.Theme(accent: "#38f"), problem: accent),
    Row(name: "with alpha", theme: P.Theme(accent: "#3b82f6ff"), problem: accent),
    Row(name: "five digits", theme: P.Theme(accent: "#3b82f"), problem: accent),
    Row(name: "not hex", theme: P.Theme(accent: "#3b82fg"), problem: accent),
    Row(name: "a name", theme: P.Theme(accent: "blue"), problem: accent),
    Row(name: "full-width digits", theme: P.Theme(accent: "#３b82f6"), problem: accent),
    Row(name: "radius 0", theme: P.Theme(cornerRadius: 0), problem: nil),
    Row(name: "radius 32", theme: P.Theme(cornerRadius: 32), problem: nil),
    Row(name: "radius -1", theme: P.Theme(cornerRadius: -1), problem: radius),
    Row(name: "radius 33", theme: P.Theme(cornerRadius: 33), problem: radius),
    Row(name: "radius max", theme: P.Theme(cornerRadius: .max), problem: radius),
    Row(name: "font", theme: P.Theme(fontFamily: "Avenir Next"), problem: nil),
    Row(
      name: "font of 100", theme: P.Theme(fontFamily: String(repeating: "a", count: 100)),
      problem: nil),
    Row(
      name: "font of 101", theme: P.Theme(fontFamily: String(repeating: "a", count: 101)),
      problem: font),
    Row(name: "empty font", theme: P.Theme(fontFamily: ""), problem: font),
    Row(name: "blank font", theme: P.Theme(fontFamily: " \t"), problem: font),
  ]

  @Test(arguments: rows)
  func theHelperChecksEachTheme(row: Row) {
    var settings = P.Settings.defaults
    settings.theme = row.theme
    #expect(SettingsCheck.problem(in: settings) == row.problem)
  }

  @Test func settingsWithoutAThemeAreFine() {
    #expect(SettingsCheck.problem(in: .defaults) == nil)
  }

  @Test func aThemeProblemNeverRepeatsTheValue() {
    var settings = P.Settings.defaults
    settings.theme = P.Theme(accent: "#secret")
    #expect(SettingsCheck.problem(in: settings)?.contains("secret") == false)
  }
}

/// The accent contrast guard (S16 UI review 1, item 1): text on the accent
/// and the selection outline on the black panel must stay readable, whatever
/// colour the host sends.
@Suite struct HostThemeContrastTests {
  static let white = ShelfColor(red: 1, green: 1, blue: 1)
  static let black = ShelfColor(red: 0, green: 0, blue: 0)

  struct Row: Sendable, CustomTestStringConvertible {
    let accent: String
    /// `true`: white text on the accent; `false`: black.
    let whiteOnAccent: Bool
    /// `true`: the outline is the accent; `false`: Tote's blue.
    let outlineIsAccent: Bool
    var testDescription: String { accent }
  }

  static let rows: [Row] = [
    Row(accent: "#000000", whiteOnAccent: true, outlineIsAccent: false),
    Row(accent: "#1c1c1e", whiteOnAccent: true, outlineIsAccent: false),
    Row(accent: "#2a9d8f", whiteOnAccent: true, outlineIsAccent: true),
    Row(accent: "#e76f51", whiteOnAccent: true, outlineIsAccent: true),
    Row(accent: "#4290ff", whiteOnAccent: true, outlineIsAccent: true),
    Row(accent: "#ffd60a", whiteOnAccent: false, outlineIsAccent: true),
    Row(accent: "#ffffff", whiteOnAccent: false, outlineIsAccent: true),
  ]

  @Test(arguments: rows)
  func textOnTheAccentAndTheOutlineStayReadable(row: Row) {
    let theme = HostTheme(ToteProtocol.Theme(accent: row.accent))
    #expect(theme.onAccent == (row.whiteOnAccent ? Self.white : Self.black))
    #expect(theme.outline == (row.outlineIsAccent ? theme.accent : HostTheme.tote.accent))
  }

  @Test func totesOwnBlueKeepsWhiteTextAndItsOwnOutline() {
    #expect(HostTheme.tote.onAccent == Self.white)
    #expect(HostTheme.tote.outline == HostTheme.tote.accent)
  }

  /// WCAG 2 relative luminance, the base of both rules.
  @Test func luminanceFollowsWCAG() {
    #expect(HostTheme.luminance(of: Self.black) == 0)
    #expect(abs(HostTheme.luminance(of: Self.white) - 1) < 1e-9)
    #expect(abs(HostTheme.luminance(of: ShelfColor(hex: "#808080")!) - 0.2159) < 0.001)
  }
}
