import AppKit
import Testing
import ToteCore

@testable import ToteUI

/// AppKit key events to the shelf's plain key values, and the panel handing
/// them over. Every event is built in the test and passed in by hand: no key
/// is typed on the real keyboard.
@MainActor @Suite struct ShelfKeyEventTests {
  static func event(
    code: UInt16, _ characters: String, _ flags: NSEvent.ModifierFlags = []
  ) -> NSEvent {
    NSEvent.keyEvent(
      with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0,
      context: nil, characters: characters, charactersIgnoringModifiers: characters,
      isARepeat: false, keyCode: code)!
  }

  nonisolated static let cases: [(UInt16, String, NSEvent.ModifierFlags, ShelfKeyPress?)] = [
    // Arrow keys carry the function and numeric-pad flags; they are not
    // modifiers the shelf cares about.
    (123, "\u{F702}", [.function, .numericPad], ShelfKeyPress(.left)),
    (124, "\u{F703}", [.function, .numericPad], ShelfKeyPress(.right)),
    (125, "\u{F701}", [.function, .numericPad], ShelfKeyPress(.down)),
    (126, "\u{F700}", [.function, .numericPad], ShelfKeyPress(.up)),
    (
      124, "\u{F703}", [.function, .numericPad, .command],
      ShelfKeyPress(.right, modifiers: .command)
    ),
    (49, " ", [], ShelfKeyPress(.space)),
    (36, "\r", [], ShelfKeyPress(.enter)),
    // The Enter key on the number pad.
    (76, "\u{3}", [], ShelfKeyPress(.enter)),
    (48, "\t", [], ShelfKeyPress(.tab)),
    (53, "\u{1B}", [], ShelfKeyPress(.escape)),
    (51, "\u{7F}", [], ShelfKeyPress(.deleteBackward)),
    (8, "c", [.command], ShelfKeyPress(.character("c"), modifiers: .command)),
    (0, "A", [.shift], ShelfKeyPress(.character("A"), modifiers: .shift)),
    (14, "é", [.option], ShelfKeyPress(.character("é"), modifiers: .option)),
    (
      0, "a", [.control, .command], ShelfKeyPress(.character("a"), modifiers: [.control, .command])
    ),
    // A dead key (Option-E starts an accent) types nothing yet.
    (14, "", [.option], nil),
  ]

  @Test(arguments: cases)
  func keyEvents(
    code: UInt16, characters: String, flags: NSEvent.ModifierFlags, expected: ShelfKeyPress?
  ) {
    #expect(ShelfKeyPress(event: Self.event(code: code, characters, flags)) == expected)
  }

  @Test func thePanelHandsKeysToTheShelfBeforeAppKit() {
    let panel = NotchPanel(frame: CGRect(x: 0, y: 0, width: 400, height: 300))
    var seen: [ShelfKeyPress] = []
    panel.onKey = { press in
      seen.append(press)
      return true
    }
    panel.keyDown(with: Self.event(code: 124, "\u{F703}", [.function, .numericPad]))
    #expect(panel.performKeyEquivalent(with: Self.event(code: 8, "c", [.command])))
    #expect(seen == [ShelfKeyPress(.right), ShelfKeyPress(.character("c"), modifiers: .command)])
  }

  @Test func escStillClosesWhenTheShelfIsThere() {
    let panel = NotchPanel(frame: CGRect(x: 0, y: 0, width: 400, height: 300))
    var escapes = 0
    var keys = 0
    panel.onEscape = { escapes += 1 }
    panel.onKey = { _ in
      keys += 1
      return true
    }
    panel.keyDown(with: Self.event(code: 53, "\u{1B}"))
    #expect(escapes == 1)
    #expect(keys == 0)
  }

  @Test func aCommandKeyTheShelfDoesNotUseIsNotClaimed() {
    let panel = NotchPanel(frame: CGRect(x: 0, y: 0, width: 400, height: 300))
    panel.onKey = { _ in false }
    #expect(!panel.performKeyEquivalent(with: Self.event(code: 9, "v", [.command])))
  }
}
