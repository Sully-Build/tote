import Testing

@testable import ToteCore

/// Shortcut settings to Carbon key codes and modifier flags. Expected values
/// are the numbers from Carbon's Events.h (kVK_ANSI_*, cmdKey and friends),
/// written out by hand.
@Suite struct HotkeyPlanTests {
  typealias P = ToteProtocol

  static let letterCodes: [(P.HotkeyKey, UInt32)] = [
    (.a, 0x00), (.s, 0x01), (.d, 0x02), (.f, 0x03), (.h, 0x04), (.g, 0x05), (.z, 0x06),
    (.x, 0x07), (.c, 0x08), (.v, 0x09), (.b, 0x0B), (.q, 0x0C), (.w, 0x0D), (.e, 0x0E),
    (.r, 0x0F), (.y, 0x10), (.t, 0x11), (.o, 0x1F), (.u, 0x20), (.i, 0x22), (.p, 0x23),
    (.l, 0x25), (.j, 0x26), (.k, 0x28), (.n, 0x2D), (.m, 0x2E),
  ]

  @Test(arguments: letterCodes)
  func lettersMapToTheirUSKeyCode(key: P.HotkeyKey, code: UInt32) {
    #expect(HotkeyPlan.keyCode(for: key) == code)
  }

  @Test func everyLetterIsInTheTable() {
    #expect(Set(Self.letterCodes.map(\.0)) == Set(P.HotkeyKey.allCases))
  }

  /// Digit index: 1 is the newest clip (index 0) ... 9 is index 8, and 0 is
  /// the tenth (index 9). The same order as S10's `^⌘N` card badges.
  static let digitCodes: [(Int, Int, UInt32)] = [
    (1, 0, 0x12), (2, 1, 0x13), (3, 2, 0x14), (4, 3, 0x15), (5, 4, 0x17), (6, 5, 0x16),
    (7, 6, 0x1A), (8, 7, 0x1C), (9, 8, 0x19), (0, 9, 0x1D),
  ]

  @Test(arguments: digitCodes)
  func digitsPasteFromTheNewest(digit: Int, index: Int, code: UInt32) {
    #expect(HotkeyPlan.recentIndex(forDigit: digit) == index)
    #expect(HotkeyPlan.digitKeyCode(forRecentIndex: index) == code)
  }

  static let modifierFlags: [([P.HotkeyModifier], UInt32)] = [
    ([.command], 0x0100),
    ([.shift], 0x0200),
    ([.option], 0x0800),
    ([.control], 0x1000),
    ([.control, .command], 0x1100),
    ([.command, .control], 0x1100),
    ([.command, .shift], 0x0300),
    ([.shift, .command], 0x0300),
    ([.command, .command], 0x0100),
    ([.command, .control, .option, .shift], 0x1B00),
    ([], 0),
  ]

  @Test(arguments: modifierFlags)
  func modifiersBecomeCarbonFlags(modifiers: [P.HotkeyModifier], flags: UInt32) {
    #expect(HotkeyPlan.carbonModifiers(for: modifiers) == flags)
  }

  /// The default plan (item R9): Cmd+Shift+V opens the notch, Ctrl+Cmd+digit
  /// pastes. kVK_ANSI_V is 0x09; cmdKey | shiftKey is 0x0300, cmdKey |
  /// controlKey is 0x1100.
  static let defaultBindings: [(HotkeyCommand, HotkeyCombo)] =
    [(.openNotch, HotkeyCombo(keyCode: 0x09, carbonModifiers: 0x0300))]
    + digitCodes.map { _, index, code in
      (.pasteRecent(index: index), HotkeyCombo(keyCode: code, carbonModifiers: 0x1100))
    }

  @Test func theDefaultsAreElevenShortcuts() {
    #expect(HotkeyPlan.bindings(for: .defaults).count == 11)
  }

  @Test(arguments: defaultBindings)
  func theDefaultPlanBindsEachCommand(command: HotkeyCommand, combo: HotkeyCombo) {
    #expect(HotkeyPlan.bindings(for: .defaults)[command] == combo)
  }

  /// The old default is no longer in the plan unless the host sets it.
  @Test func ctrlCmdVIsNotADefault() {
    let ctrlCmdV = HotkeyCombo(keyCode: 0x09, carbonModifiers: 0x1100)
    #expect(!HotkeyPlan.bindings(for: .defaults).values.contains(ctrlCmdV))
    let hostSet = HotkeyPlan.bindings(
      for: P.Shortcuts(openNotch: P.Hotkey(key: .v, modifiers: [.control, .command])))
    #expect(hostSet == [.openNotch: ctrlCmdV])
  }

  @Test func eachShortcutIsOnItsOwn() {
    #expect(HotkeyPlan.bindings(for: P.Shortcuts()).isEmpty)
    let onlyOpen = HotkeyPlan.bindings(
      for: P.Shortcuts(openNotch: P.Hotkey(key: .k, modifiers: [.option])))
    #expect(onlyOpen == [.openNotch: HotkeyCombo(keyCode: 0x28, carbonModifiers: 0x0800)])
    let onlyRecent = HotkeyPlan.bindings(
      for: P.Shortcuts(pasteRecent: P.DigitHotkeys(modifiers: [.option, .shift])))
    #expect(Set(onlyRecent.keys) == Set((0...9).map { HotkeyCommand.pasteRecent(index: $0) }))
    #expect(onlyRecent.values.allSatisfy { $0.carbonModifiers == 0x0A00 })
  }
}
