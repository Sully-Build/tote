import Testing

@testable import ToteCore

/// Keyboard intent mapping (BUILD_PLAN S10 proof): every key the shelf
/// reads, in both focus states, and the keys it must leave alone.
@Suite struct ShelfKeyMapTests {
  static func press(_ key: ShelfKey, _ modifiers: ShelfModifiers = []) -> ShelfKeyPress {
    ShelfKeyPress(key, modifiers: modifiers)
  }

  static let cardCases: [(ShelfKeyPress, ShelfCommand?)] = [
    // Arrows move along the row; Command jumps to an end.
    (press(.left), .move(.previous)),
    (press(.right), .move(.next)),
    (press(.left, .shift), .move(.previous)),
    (press(.right, .option), .move(.next)),
    (press(.left, .command), .move(.first)),
    (press(.right, .command), .move(.last)),
    // Control+arrows belong to macOS (Spaces, Mission Control).
    (press(.left, .control), nil),
    (press(.right, .control), nil),
    // Up goes to the search field above the row; down has nowhere to go
    // in a single row.
    (press(.up), .focusSearch(typing: nil)),
    (press(.down), nil),
    // Space previews, Enter uses the card, Command-C copies it.
    (press(.space), .togglePreview),
    (press(.space, .command), nil),
    (press(.enter), .activate),
    (press(.enter, .command), nil),
    (press(.enter, .shift), nil),
    (press(.character("c"), .command), .copy),
    (press(.character("C"), [.command, .shift]), nil),
    (press(.character("f"), .command), .focusSearch(typing: nil)),
    (press(.tab), .focusSearch(typing: nil)),
    // Typing goes to the search field, with the key that was typed.
    (press(.character("a")), .focusSearch(typing: "a")),
    (press(.character("A"), .shift), .focusSearch(typing: "A")),
    (press(.character("@"), .shift), .focusSearch(typing: "@")),
    (press(.character("7")), .focusSearch(typing: "7")),
    (press(.character("é"), .option), .focusSearch(typing: "é")),
    (press(.character("東")), .focusSearch(typing: "東")),
    (press(.character("🙂")), .focusSearch(typing: "🙂")),
    (press(.deleteBackward), .deleteBackwardInSearch),
    // Shortcuts with Command or Control are not typing.
    (press(.character("v"), .command), nil),
    (press(.character("a"), .command), nil),
    (press(.character("q"), .command), nil),
    (press(.character("a"), .control), nil),
    // Control characters and Esc are not typing either; the panel closes
    // the shelf on Esc.
    (press(.character("\u{1B}")), nil),
    (press(.character("\u{7F}")), nil),
    (press(.escape), nil),
  ]

  @Test(arguments: cardCases)
  func inTheCardRow(press: ShelfKeyPress, expected: ShelfCommand?) {
    #expect(ShelfKeyMap.command(for: press, focus: .cards) == expected)
  }

  static let searchCases: [(ShelfKeyPress, ShelfCommand?)] = [
    // Down or Tab go back to the cards; Enter uses the selected card (the
    // best match), so type-then-Enter pastes.
    (press(.down), .focusCards),
    (press(.tab), .focusCards),
    (press(.enter), .activate),
    // Everything else is text editing and stays with the text field.
    (press(.left), nil),
    (press(.right), nil),
    (press(.left, .command), nil),
    (press(.up), nil),
    (press(.space), nil),
    (press(.character("a")), nil),
    (press(.character("c"), .command), nil),
    (press(.deleteBackward), nil),
    (press(.escape), nil),
  ]

  @Test(arguments: searchCases)
  func inTheSearchField(press: ShelfKeyPress, expected: ShelfCommand?) {
    #expect(ShelfKeyMap.command(for: press, focus: .search) == expected)
  }

  // MARK: S12: the expanded view's grid

  static let expandedCardCases: [(ShelfKeyPress, ShelfCommand?)] = [
    // Up and Down move a row; Command jumps to the first or last card.
    (press(.up), .move(.up)),
    (press(.down), .move(.down)),
    (press(.up, .shift), .move(.up)),
    (press(.down, .option), .move(.down)),
    (press(.up, .command), .move(.first)),
    (press(.down, .command), .move(.last)),
    (press(.up, .control), nil),
    (press(.down, .control), nil),
    // The rest is the shelf's keyboard.
    (press(.left), .move(.previous)),
    (press(.right, .command), .move(.last)),
    (press(.space), .togglePreview),
    (press(.enter), .activate),
    (press(.tab), .focusSearch(typing: nil)),
    (press(.character("c"), .command), .copy),
    (press(.character("a")), .focusSearch(typing: "a")),
    (press(.escape), nil),
  ]

  @Test(arguments: expandedCardCases)
  func inTheExpandedGrid(press: ShelfKeyPress, expected: ShelfCommand?) {
    #expect(ShelfKeyMap.command(for: press, focus: .cards, size: .expanded) == expected)
  }

  /// The search field edits text in both sizes.
  @Test(arguments: searchCases)
  func inTheSearchFieldOfTheExpandedView(press: ShelfKeyPress, expected: ShelfCommand?) {
    #expect(ShelfKeyMap.command(for: press, focus: .search, size: .expanded) == expected)
  }

  /// The shelf's keyboard does not change with the size parameter.
  @Test(arguments: cardCases)
  func theShelfSizeIsTheS10Keyboard(press: ShelfKeyPress, expected: ShelfCommand?) {
    #expect(ShelfKeyMap.command(for: press, focus: .cards, size: .shelf) == expected)
  }
}
