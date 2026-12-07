import Foundation
import Testing

@testable import ToteCore

/// What a category may be called (BUILD_PLAN S12). One line on a chip,
/// not empty, not too long, and not the name of another category.
@Suite struct CategoryNameTests {
  static let existing = [
    ClipCategory(id: 1, name: "Brand", position: 0),
    ClipCategory(id: 2, name: "Replies", position: 1),
    ClipCategory(id: 3, name: "Café notes", position: 2),
  ]

  static let cases: [(String, ClipCategory.ID?, Result<String, CategoryNameProblem>)] = [
    ("Snippets", nil, .success("Snippets")),
    ("  Snippets \n", nil, .success("Snippets")),  // ends trimmed
    ("Two\nlines", nil, .success("Two lines")),  // a chip is one line
    ("Tabs\t\tand   spaces", nil, .success("Tabs and spaces")),  // runs become one space
    ("", nil, .failure(.empty)),
    ("   \n\t ", nil, .failure(.empty)),
    ("東京", nil, .success("東京")),
    ("🙂", nil, .success("🙂")),
    (String(repeating: "a", count: 32), nil, .success(String(repeating: "a", count: 32))),
    (String(repeating: "a", count: 33), nil, .failure(.tooLong)),
    // Counted in characters as a person sees them, not bytes.
    (String(repeating: "é", count: 32), nil, .success(String(repeating: "é", count: 32))),
    (String(repeating: "👩‍👩‍👧", count: 32), nil, .success(String(repeating: "👩‍👩‍👧", count: 32))),
    // One character piled with combining marks: too long, not one letter.
    ("e" + String(repeating: "\u{301}", count: 500), nil, .failure(.tooLong)),
    ("Brand", nil, .failure(.taken)),
    ("brand", nil, .failure(.taken)),  // case does not make it another name
    (" BRAND ", nil, .failure(.taken)),
    ("Cafe notes", nil, .success("Cafe notes")),  // accents do
    // Renaming a category to its own name, or a new case of it, is fine.
    ("Brand", 1, .success("Brand")),
    ("brand", 1, .success("brand")),
    ("Brand", 2, .failure(.taken)),
    // White space counts toward what the check reads, so a short word
    // after thousands of blank lines is refused, not searched for.
    (String(repeating: "\n", count: 4_096) + "Brand", nil, .failure(.tooLong)),
    (String(repeating: "\n", count: 4_000) + "Fresh", nil, .success("Fresh")),
  ]

  @Test(arguments: cases)
  func check(raw: String, editing: ClipCategory.ID?, expected: Result<String, CategoryNameProblem>)
  {
    #expect(CategoryName.check(raw, among: Self.existing, editing: editing) == expected)
  }

  @Test func everyProblemHasAShortMessage() {
    #expect(CategoryNameProblem.empty.message == "Type a name.")
    #expect(CategoryNameProblem.tooLong.message == "Use 32 characters or fewer.")
    #expect(CategoryNameProblem.taken.message == "You already have a category with this name.")
  }

  /// The shapes of a huge paste that make text code slow. Built inside
  /// the test, so the test log names the shape, not 8 MB of text.
  enum HugePaste: CaseIterable {
    case oneLongWord, blankLinesFirst, oneCharacterOfMarks, manySpaces

    var text: String {
      switch self {
      case .oneLongWord: String(repeating: "a", count: 8_000_000)
      case .blankLinesFirst: String(repeating: "\n", count: 8_000_000) + "Brand"
      case .oneCharacterOfMarks: "e" + String(repeating: "\u{301}", count: 4_000_000)
      case .manySpaces: String(repeating: "a b\t", count: 2_000_000)
      }
    }
  }

  /// Worst case (AGENTS.md): 8 MB pasted into the name field. The check
  /// reads a bounded prefix, whatever the shape. Measured: under 0.2 ms
  /// each in a debug build; reading all of the blank lines took 230 ms.
  @Test(arguments: HugePaste.allCases)
  func aHugePasteIsCheckedQuickly(shape: HugePaste) {
    let raw = shape.text
    let result = expectWithinBudget(.milliseconds(250)) {
      CategoryName.check(raw, among: Self.existing, editing: nil)
    }
    #expect(result == .failure(.tooLong))
  }
}
