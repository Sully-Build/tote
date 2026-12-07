import AppKit
import ToteCore

extension ShelfKeyPress {
  /// The shelf's view of an AppKit key event. Keys are found by key code
  /// (the same on every keyboard layout); other keys by the characters they
  /// type, so Shift and Option apply. `nil` for a key that types nothing
  /// (a dead key that starts an accent).
  public init?(event: NSEvent) {
    var modifiers: ShelfModifiers = []
    let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
    if flags.contains(.shift) { modifiers.insert(.shift) }
    if flags.contains(.control) { modifiers.insert(.control) }
    if flags.contains(.option) { modifiers.insert(.option) }
    if flags.contains(.command) { modifiers.insert(.command) }

    let key: ShelfKey
    switch event.keyCode {
    case 123: key = .left
    case 124: key = .right
    case 125: key = .down
    case 126: key = .up
    case 49: key = .space
    case 36, 76: key = .enter
    case 48: key = .tab
    case 53: key = .escape
    case 51: key = .deleteBackward
    default:
      guard let character = event.characters?.first else { return nil }
      key = .character(character)
    }
    self.init(key, modifiers: modifiers, isRepeat: event.type == .keyDown && event.isARepeat)
  }
}
