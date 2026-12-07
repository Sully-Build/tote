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
    ([.command, .command], 0x0100),
    ([.command, .control, .option, .shift], 0x1B00),
    ([], 0),
  ]

  @Test(arguments: modifierFlags)
  func modifiersBecomeCarbonFlags(modifiers: [P.HotkeyModifier], flags: UInt32) {
    #expect(HotkeyPlan.carbonModifiers(for: modifiers) == flags)
  }

  @Test func theDefaultsAreElevenShortcuts() {
    let bindings = HotkeyPlan.bindings(for: .defaults)
    let ctrlCmd: UInt32 = 0x1100
    #expect(bindings.count == 11)
    #expect(bindings[.openNotch] == HotkeyCombo(keyCode: 0x09, carbonModifiers: ctrlCmd))
    #expect(
      bindings[.pasteRecent(index: 0)] == HotkeyCombo(keyCode: 0x12, carbonModifiers: ctrlCmd))
    #expect(
      bindings[.pasteRecent(index: 9)] == HotkeyCombo(keyCode: 0x1D, carbonModifiers: ctrlCmd))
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
