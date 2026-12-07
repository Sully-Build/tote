/// Where typing goes in the open shelf.
public enum ShelfFocus: Sendable, Hashable {
  /// The card row: arrows move, Space previews, Enter pastes.
  case cards
  /// The search field: keys edit the text.
  case search
}

/// A key the shelf may act on, already turned from an AppKit or SwiftUI
/// key event into plain values so the mapping can be tested.
public enum ShelfKey: Sendable, Hashable {
  case left, right, up, down
  case space, enter, tab, escape, deleteBackward
  /// Any other key, as the character it types (with Shift and Option
  /// applied).
  case character(Character)
}

public struct ShelfModifiers: OptionSet, Sendable, Hashable {
  public let rawValue: Int
  public init(rawValue: Int) { self.rawValue = rawValue }

  public static let shift = ShelfModifiers(rawValue: 1 << 0)
  public static let control = ShelfModifiers(rawValue: 1 << 1)
  public static let option = ShelfModifiers(rawValue: 1 << 2)
  public static let command = ShelfModifiers(rawValue: 1 << 3)
}

public struct ShelfKeyPress: Sendable, Hashable {
  public var key: ShelfKey
  public var modifiers: ShelfModifiers

  public init(_ key: ShelfKey, modifiers: ShelfModifiers = []) {
    self.key = key
    self.modifiers = modifiers
  }
}

public enum ShelfMove: Sendable, Hashable {
  case previous, next, first, last
  /// A row up or down in the expanded view's grid (S12).
  case up, down
}

/// What a key asks the shelf to do.
public enum ShelfCommand: Sendable, Hashable {
  case move(ShelfMove)
  /// Space: show or hide the preview of the selected card (S11 draws it).
  case togglePreview
  /// Enter: paste the selected card (or copy it, without Accessibility).
  case activate
  /// Command-C: copy the selected card.
  case copy
  /// Move focus to the search field, and type `typing` into it if set.
  case focusSearch(typing: String?)
  /// Backspace in the card row deletes the last search character.
  case deleteBackwardInSearch
  case focusCards
}

/// The shelf keyboard (DESIGN.md section 3: arrows move between cards,
/// Space previews, Enter pastes, Command-C copies, type to search).
///
/// Two focus states keep the keys apart. In the card row, every key is the
/// shelf's and a typed character moves focus to search with that
/// character. In the search field, keys edit text (arrows move the caret,
/// Space types a space), and only Enter, Down and Tab reach the shelf.
/// `nil` means "not ours": the key goes on to the text field or to macOS.
///
/// In the expanded view's grid (S12), Up and Down move a row (Command: to
/// the first or last card); the model sends Up on the top row to search.
public enum ShelfKeyMap {
  public static func command(
    for press: ShelfKeyPress, focus: ShelfFocus, size: NotchSize = .shelf
  ) -> ShelfCommand? {
    switch focus {
    case .cards: size == .expanded ? gridCommand(press) : cardCommand(press)
    case .search: searchCommand(press)
    }
  }

  private static func gridCommand(_ press: ShelfKeyPress) -> ShelfCommand? {
    let mods = press.modifiers
    switch press.key {
    case .up where !mods.contains(.control):
      return .move(mods.contains(.command) ? .first : .up)
    case .down where !mods.contains(.control):
      return .move(mods.contains(.command) ? .last : .down)
    default:
      return cardCommand(press)
    }
  }

  private static func cardCommand(_ press: ShelfKeyPress) -> ShelfCommand? {
    let mods = press.modifiers
    let plain = mods.isEmpty
    // Control belongs to macOS (Spaces, Mission Control) and to S8's
    // Ctrl+Cmd hotkeys, never to the shelf.
    if mods.contains(.control) { return nil }
    switch press.key {
    case .left: return .move(mods.contains(.command) ? .first : .previous)
    case .right: return .move(mods.contains(.command) ? .last : .next)
    case .up: return plain ? .focusSearch(typing: nil) : nil
    case .down: return nil
    case .space: return plain ? .togglePreview : nil
    case .enter: return plain ? .activate : nil
    case .tab: return plain ? .focusSearch(typing: nil) : nil
    case .escape: return nil
    case .deleteBackward: return plain ? .deleteBackwardInSearch : nil
    case .character(let character):
      if mods == .command {
        switch character {
        case "c": return .copy
        case "f": return .focusSearch(typing: nil)
        default: return nil
        }
      }
      if mods.contains(.command) { return nil }
      return isTyped(character) ? .focusSearch(typing: String(character)) : nil
    }
  }

  private static func searchCommand(_ press: ShelfKeyPress) -> ShelfCommand? {
    guard press.modifiers.isEmpty else { return nil }
    switch press.key {
    case .down, .tab: return .focusCards
    case .enter: return .activate
    default: return nil
    }
  }

  /// Ctrl+Return opens the selected card's menu (item R4a, user decision
  /// FINAL), from the card row and the search field. Control alone: Return
  /// pastes, and the other modifiers keep their own meaning.
  public static func opensCardMenu(_ press: ShelfKeyPress) -> Bool {
    press.key == .enter && press.modifiers == .control
  }

  /// A character a person typed as text: not a control character (Esc,
  /// Delete) and not white space (Space and Tab have their own keys).
  private static func isTyped(_ character: Character) -> Bool {
    !character.isWhitespace
      && !character.unicodeScalars.contains { $0.properties.generalCategory == .control }
  }
}
