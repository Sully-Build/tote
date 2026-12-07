import Foundation
import Testing

@testable import ToteCore

/// The shortcut part of the settings: defaults, what an absent field means,
/// and the check that keeps a global shortcut from taking a plain key.
@Suite struct ShortcutSettingsTests {
  typealias P = ToteProtocol

  static func settings(shortcuts: P.Shortcuts?) -> P.Settings {
    P.Settings(
      paused: false, retention: .days30, ignoredApps: [], skippedTypes: [], clickAction: .paste,
      screens: [], shortcuts: shortcuts)
  }

  /// DESIGN.md decision 13 and section 3: Ctrl+Cmd+V opens the notch,
  /// Ctrl+Cmd+0-9 paste the last 10.
  @Test func defaultsAreCtrlCmdVAndCtrlCmdDigits() {
    #expect(
      P.Shortcuts.defaults
        == P.Shortcuts(
          openNotch: P.Hotkey(key: .v, modifiers: [.control, .command]),
          pasteRecent: P.DigitHotkeys(modifiers: [.control, .command])))
    #expect(P.Settings.defaults.shortcuts == P.Shortcuts.defaults)
  }

  /// A host that does not know about shortcuts sends none: Tote still has
  /// its default shortcuts. `{}` is how a host turns both off.
  @Test func absentShortcutsMeanTheDefaults() {
    #expect(Self.settings(shortcuts: nil).shortcutsInForce == P.Shortcuts.defaults)
    #expect(Self.settings(shortcuts: P.Shortcuts()).shortcutsInForce == P.Shortcuts())
  }

  static let modifierCases: [([P.HotkeyModifier], Bool)] = [
    ([.control, .command], true),
    ([.command], true),
    ([.control], true),
    ([.option], true),
    ([.shift, .option], true),
    ([.command, .command], true),
    ([], false),
    ([.shift], false),
    ([.shift, .shift], false),
  ]

  /// A shortcut with no modifier, or with Shift only, would take a key the
  /// user types in every app. The helper refuses it rather than register it.
  @Test(arguments: modifierCases)
  func openNotchNeedsCommandControlOrOption(modifiers: [P.HotkeyModifier], valid: Bool) {
    let problem = SettingsCheck.problem(
      in: Self.settings(
        shortcuts: P.Shortcuts(openNotch: P.Hotkey(key: .k, modifiers: modifiers))))
    #expect(
      problem
        == (valid
          ? nil : "$.settings.shortcuts.openNotch.modifiers: must hold command, control or option"))
  }

  @Test(arguments: modifierCases)
  func pasteRecentNeedsCommandControlOrOption(modifiers: [P.HotkeyModifier], valid: Bool) {
    let problem = SettingsCheck.problem(
      in: Self.settings(
        shortcuts: P.Shortcuts(pasteRecent: P.DigitHotkeys(modifiers: modifiers))))
    #expect(
      problem
        == (valid
          ? nil
          : "$.settings.shortcuts.pasteRecent.modifiers: must hold command, control or option"))
  }

  @Test func noShortcutsAndDefaultShortcutsPassTheCheck() {
    #expect(SettingsCheck.problem(in: Self.settings(shortcuts: nil)) == nil)
    #expect(SettingsCheck.problem(in: Self.settings(shortcuts: P.Shortcuts())) == nil)
    #expect(SettingsCheck.problem(in: P.Settings.defaults) == nil)
  }
}
