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
