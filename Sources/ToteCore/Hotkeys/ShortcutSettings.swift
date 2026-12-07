extension ToteProtocol.Shortcuts {
  /// DESIGN.md decision 13 and section 3: Cmd+Shift+V opens the notch,
  /// Ctrl+Cmd+1 to 0 paste the last 10 clips. While Tote holds Cmd+Shift+V,
  /// apps that use it for "Paste and Match Style" (Slack, Google Docs and
  /// many web apps) lose that shortcut; a host that wants it back sets its
  /// own `openNotch` (decisions.md Q3).
  public static let defaults = Self(
    openNotch: ToteProtocol.Hotkey(key: .v, modifiers: [.command, .shift]),
    pasteRecent: ToteProtocol.DigitHotkeys(modifiers: [.control, .command]))
}

extension ToteProtocol.Settings {
  /// The shortcuts Tote registers. A host that predates shortcuts sends no
  /// `shortcuts` field; it must still get the default ones, so absent means
  /// the defaults. A host turns them off with `{}`.
  public var shortcutsInForce: ToteProtocol.Shortcuts { shortcuts ?? .defaults }
}

extension SettingsCheck {
  /// A global shortcut takes its key combination from every app. With no
  /// modifier, or Shift only, it would take a key the user types (Shift+A is
  /// a capital A), so one of these must be held.
  static let requiredModifiers: Set<ToteProtocol.HotkeyModifier> = [.command, .control, .option]

  static func shortcutProblem(in settings: ToteProtocol.Settings) -> String? {
    let shortcuts = settings.shortcutsInForce
    let reason = "must hold command, control or option"
    if let open = shortcuts.openNotch, requiredModifiers.isDisjoint(with: open.modifiers) {
      return "$.settings.shortcuts.openNotch.modifiers: \(reason)"
    }
    if let recent = shortcuts.pasteRecent, requiredModifiers.isDisjoint(with: recent.modifiers) {
      return "$.settings.shortcuts.pasteRecent.modifiers: \(reason)"
    }
    return nil
  }
}
