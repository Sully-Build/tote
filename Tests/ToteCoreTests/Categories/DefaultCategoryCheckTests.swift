import Testing

@testable import ToteCore

/// R5: the host's default categories are checked before anything is added
/// or recorded. A bad list is refused whole, like a bad action list (S16):
/// half a list added would leave the record of seen ids out of step with
/// what the host meant.
@Suite struct DefaultCategoryCheckTests {
  typealias P = ToteProtocol

  static func entry(_ id: String, _ name: String, _ color: P.CategoryColor = .blue)
    -> P.DefaultCategory
  {
    P.DefaultCategory(id: id, name: name, color: color)
  }

  struct Row: Sendable, CustomTestStringConvertible {
    let name: String
    let categories: [P.DefaultCategory]
    let problem: String?
    var testDescription: String { name }
  }

  static let rows: [Row] = [
    Row(name: "none", categories: [], problem: nil),
    Row(
      name: "two good ones",
      categories: [entry("prompts", "Prompts", .purple), entry("snippets", "Snippets", .teal)],
      problem: nil),
    Row(
      name: "empty id", categories: [entry("", "A")],
      problem: "$.categories[0].id: must not be empty"),
    Row(
      name: "id of 100", categories: [entry(String(repeating: "i", count: 100), "A")],
      problem: nil),
    Row(
      name: "id of 101",
      categories: [entry("a", "A"), entry(String(repeating: "i", count: 101), "B")],
      problem: "$.categories[1].id: at most 100 characters"),
    Row(
      name: "same id twice",
      categories: [entry("a", "A"), entry("b", "B"), entry("a", "C")],
      problem: "$.categories[2].id: used by an earlier default"),
    Row(
      name: "empty name", categories: [entry("a", "A"), entry("b", "")],
      problem: "$.categories[1].name: must have text"),
    Row(
      name: "blank name", categories: [entry("a", " \n\t ")],
      problem: "$.categories[0].name: must have text"),
    Row(
      name: "name of 32", categories: [entry("a", String(repeating: "n", count: 32))],
      problem: nil),
    Row(
      name: "name of 33", categories: [entry("a", String(repeating: "n", count: 33))],
      problem: "$.categories[0].name: at most 32 characters"),
    Row(
      name: "name of 32 emoji", categories: [entry("a", String(repeating: "👍🏽", count: 32))],
      problem: nil),
    // The same clean-up as a typed name: blank ends and runs do not count.
    Row(
      name: "name of 32 with blank ends",
      categories: [entry("a", "  " + String(repeating: "n", count: 32) + "\n")], problem: nil),
    Row(
      name: "same name twice, other case",
      categories: [entry("a", "Prompts"), entry("b", "prompts")],
      problem: "$.categories[1].name: used by an earlier default"),
    Row(
      name: "same name twice, other spacing",
      categories: [entry("a", "Bug  reports"), entry("b", " Bug reports")],
      problem: "$.categories[1].name: used by an earlier default"),
    Row(
      name: "12, the most",
      categories: (0..<DefaultCategoryCheck.maxCount).map { entry("d\($0)", "Name \($0)") },
      problem: nil),
    Row(
      name: "13, too many",
      categories: (0...DefaultCategoryCheck.maxCount).map { entry("d\($0)", "Name \($0)") },
      problem: "$.categories: at most 12 defaults"),
  ]

  @Test(arguments: rows)
  func theHelperChecksEachList(row: Row) {
    #expect(DefaultCategoryCheck.problem(in: row.categories) == row.problem)
  }

  /// The text names the field and the rule only, never the host's id or
  /// name (the same form as `SettingsCheck` and `HostActionCheck`).
  @Test func aProblemNeverRepeatsTheValue() {
    let sameID = DefaultCategoryCheck.problem(in: [
      Self.entry("secret-id", "One"), Self.entry("secret-id", "Two"),
    ])
    let sameName = DefaultCategoryCheck.problem(in: [
      Self.entry("a", "Secret name"), Self.entry("b", "secret NAME"),
    ])
    #expect(sameID?.contains("secret") == false)
    #expect(sameName?.lowercased().contains("secret") == false)
  }

  /// The wire colour and the store's colour are the same fixed set.
  @Test func everyWireColourIsACategoryColour() {
    #expect(P.CategoryColor.allCases.map(\.rawValue) == CategoryColor.allCases.map(\.rawValue))
    for color in P.CategoryColor.allCases {
      #expect(CategoryColor(color).rawValue == color.rawValue)
    }
  }
}
