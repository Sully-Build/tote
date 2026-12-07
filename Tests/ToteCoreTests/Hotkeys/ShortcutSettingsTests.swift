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

  /// DESIGN.md decision 13 and section 3 (item R9, decisions.md Q3):
  /// Cmd+Shift+V opens the notch, Ctrl+Cmd+1 to 0 paste the last 10.
  @Test func defaultsAreCmdShiftVAndCtrlCmdDigits() {
    #expect(
      P.Shortcuts.defaults
        == P.Shortcuts(
          openNotch: P.Hotkey(key: .v, modifiers: [.command, .shift]),
          pasteRecent: P.DigitHotkeys(modifiers: [.control, .command])))
    #expect(P.Settings.defaults.shortcuts == P.Shortcuts.defaults)
  }

  static let cmdShiftV = P.Hotkey(key: .v, modifiers: [.command, .shift])
  static let ctrlCmdV = P.Hotkey(key: .v, modifiers: [.control, .command])
  static let ctrlCmdDigits = P.DigitHotkeys(modifiers: [.control, .command])

  /// What the host sends, and the shortcuts in force. A host that does not
  /// know about shortcuts sends none and gets the defaults. A host that sends
  /// its own keeps them, even the old Ctrl+Cmd+V. `{}` turns both off.
  static let inForceCases: [(String, P.Shortcuts?, P.Hotkey?, P.DigitHotkeys?)] = [
    ("absent", nil, cmdShiftV, ctrlCmdDigits),
    (
      "host sets Ctrl+Cmd+V", P.Shortcuts(openNotch: ctrlCmdV, pasteRecent: ctrlCmdDigits),
      ctrlCmdV, ctrlCmdDigits
    ),
    (
      "host sets Option+K only", P.Shortcuts(openNotch: P.Hotkey(key: .k, modifiers: [.option])),
      P.Hotkey(key: .k, modifiers: [.option]), nil
    ),
    ("host sends {}", P.Shortcuts(), nil, nil),
  ]

  @Test(arguments: inForceCases)
  func theHostsShortcutsWinOverTheDefaults(
    name: String, sent: P.Shortcuts?, open: P.Hotkey?, recent: P.DigitHotkeys?
  ) {
    let inForce = Self.settings(shortcuts: sent).shortcutsInForce
    #expect(inForce.openNotch == open, "\(name)")
    #expect(inForce.pasteRecent == recent, "\(name)")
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
