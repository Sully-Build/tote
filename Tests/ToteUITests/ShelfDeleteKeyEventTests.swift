import AppKit
import Testing

@testable import ToteCore
@testable import ToteUI

/// The delete and undo keys from AppKit to the shelf (R6). Events are built
/// in the test; no key is typed on the real keyboard. Command-Delete and
/// Command-Z are taken by the shelf even when there is nothing to delete or
/// undo, so they never beep and never reach a paste (B1).
@MainActor @Suite struct ShelfDeleteKeyEventTests {
  static func event(
    code: UInt16, _ characters: String, _ flags: NSEvent.ModifierFlags = [],
    repeat isRepeat: Bool = false
  ) -> NSEvent {
    NSEvent.keyEvent(
      with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0,
      context: nil, characters: characters, charactersIgnoringModifiers: characters,
      isARepeat: isRepeat, keyCode: code)!
  }

  @Test func commandDeleteAndCommandZAreRead() {
    #expect(
      ShelfKeyPress(event: Self.event(code: 51, "\u{7F}", [.command]))
        == ShelfKeyPress(.deleteBackward, modifiers: .command))
    #expect(
      ShelfKeyPress(event: Self.event(code: 6, "z", [.command]))
        == ShelfKeyPress(.character("z"), modifiers: .command))
  }

  @Test func aHeldKeyIsMarkedAsARepeat() {
    #expect(ShelfKeyPress(event: Self.event(code: 51, "\u{7F}", repeat: true))?.isRepeat == true)
    #expect(ShelfKeyPress(event: Self.event(code: 51, "\u{7F}"))?.isRepeat == false)
  }

  @Test func thePanelGivesTheShelfCommandDeleteAndCommandZ() async {
    let model = ShelfModel(
      source: StaticShelfSource(ShelfFixtures.items), now: { ShelfFixtures.now },
      calendar: ShelfFixtures.calendar)
    model.opened()
    await model.settle()
    let panel = NotchPanel(frame: CGRect(x: 0, y: 0, width: 400, height: 300))
    panel.onKey = { model.handle($0) }

    #expect(panel.performKeyEquivalent(with: Self.event(code: 6, "z", [.command])))
    #expect(panel.performKeyEquivalent(with: Self.event(code: 51, "\u{7F}", [.command])))
  }
}
