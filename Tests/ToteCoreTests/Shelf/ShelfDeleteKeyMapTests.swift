import Testing

@testable import ToteCore

/// The delete and undo keys (R6, user decision 2), in every focus, size,
/// search state and undo state. Command-Delete deletes the selected card
/// always; plain Delete only in the card row with an empty search field.
@Suite struct ShelfDeleteKeyMapTests {
  struct Row: Sendable, CustomTestStringConvertible {
    let name: String
    let press: ShelfKeyPress
    let focus: ShelfFocus
    var size: NotchSize = .shelf
    var searchIsEmpty = true
    var undoPending = false
    let expected: ShelfCommand?
    var testDescription: String { name }
  }

  static func press(
    _ key: ShelfKey, _ modifiers: ShelfModifiers = [], repeat isRepeat: Bool = false
  ) -> ShelfKeyPress {
    ShelfKeyPress(key, modifiers: modifiers, isRepeat: isRepeat)
  }

  static let rows: [Row] = [
    // Plain Delete in the card row.
    Row(
      name: "Delete, cards, empty search", press: press(.deleteBackward), focus: .cards,
      expected: .deleteSelected),
    Row(
      name: "Delete, grid, empty search", press: press(.deleteBackward), focus: .cards,
      size: .expanded, expected: .deleteSelected),
    Row(
      name: "Delete, cards, search has text", press: press(.deleteBackward), focus: .cards,
      searchIsEmpty: false, expected: .deleteBackwardInSearch),
    Row(
      name: "Delete, grid, search has text", press: press(.deleteBackward), focus: .cards,
      size: .expanded, searchIsEmpty: false, expected: .deleteBackwardInSearch),
    Row(
      name: "held Delete, cards, empty search", press: press(.deleteBackward, repeat: true),
      focus: .cards, expected: .ignore),
    Row(
      name: "held Delete, cards, search has text", press: press(.deleteBackward, repeat: true),
      focus: .cards, searchIsEmpty: false, expected: .deleteBackwardInSearch),
    // Plain Delete in the search field is the field's own key.
    Row(
      name: "Delete, search field, empty", press: press(.deleteBackward), focus: .search,
      expected: nil),
    Row(
      name: "Delete, search field, text", press: press(.deleteBackward), focus: .search,
      searchIsEmpty: false, expected: nil),
    // Command-Delete deletes from anywhere.
    Row(
      name: "Cmd+Delete, cards", press: press(.deleteBackward, .command), focus: .cards,
      expected: .deleteSelected),
    Row(
      name: "Cmd+Delete, cards, search has text", press: press(.deleteBackward, .command),
      focus: .cards, searchIsEmpty: false, expected: .deleteSelected),
    Row(
      name: "Cmd+Delete, grid", press: press(.deleteBackward, .command), focus: .cards,
      size: .expanded, expected: .deleteSelected),
    Row(
      name: "Cmd+Delete, search field, text", press: press(.deleteBackward, .command),
      focus: .search, searchIsEmpty: false, expected: .deleteSelected),
    Row(
      name: "Cmd+Delete, search field, empty", press: press(.deleteBackward, .command),
      focus: .search, expected: .deleteSelected),
    Row(
      name: "held Cmd+Delete", press: press(.deleteBackward, .command, repeat: true),
      focus: .cards, expected: .ignore),
    // Other modifiers are not a delete.
    Row(
      name: "Option+Delete, cards", press: press(.deleteBackward, .option), focus: .cards,
      expected: nil),
    Row(
      name: "Shift+Delete, cards", press: press(.deleteBackward, .shift), focus: .cards,
      expected: nil),
    Row(
      name: "Ctrl+Delete, cards", press: press(.deleteBackward, .control), focus: .cards,
      expected: nil),
    Row(
      name: "Cmd+Shift+Delete, cards", press: press(.deleteBackward, [.command, .shift]),
      focus: .cards, expected: nil),
    // Command-Z.
    Row(
      name: "Cmd+Z, cards, undo offered", press: press(.character("z"), .command),
      focus: .cards, undoPending: true, expected: .undoDelete),
    Row(
      name: "Cmd+Z, cards, nothing to undo", press: press(.character("z"), .command),
      focus: .cards, expected: .undoDelete),
    Row(
      name: "Cmd+Z with Caps Lock, cards", press: press(.character("Z"), .command),
      focus: .cards, undoPending: true, expected: .undoDelete),
    Row(
      name: "Cmd+Z, grid", press: press(.character("z"), .command), focus: .cards,
      size: .expanded, undoPending: true, expected: .undoDelete),
    Row(
      name: "Cmd+Z, search field, undo offered", press: press(.character("z"), .command),
      focus: .search, searchIsEmpty: false, undoPending: true, expected: .undoDelete),
    Row(
      name: "Cmd+Z, search field, nothing to undo", press: press(.character("z"), .command),
      focus: .search, searchIsEmpty: false, expected: nil),
    Row(
      name: "Cmd+Shift+Z, cards", press: press(.character("Z"), [.command, .shift]),
      focus: .cards, undoPending: true, expected: nil),
    Row(
      name: "plain z types", press: press(.character("z")), focus: .cards, undoPending: true,
      expected: .focusSearch(typing: "z")),
  ]

  @Test(arguments: rows)
  func deleteAndUndoKeys(row: Row) {
    #expect(
      ShelfKeyMap.command(
        for: row.press, focus: row.focus, size: row.size, searchIsEmpty: row.searchIsEmpty,
        undoPending: row.undoPending) == row.expected)
  }
}
