import Testing

@testable import ToteCore

/// R5, user decisions 2 to 4: what Tote does with each default the host
/// sends, given the ids it has seen and the categories the user has now.
/// A default is added once, the first time its id is seen, and never again:
/// the user's rename, recolour or delete always wins over the host.
@Suite struct DefaultCategoryPlanTests {
  typealias Step = DefaultCategoryPlan.Step

  static func host(_ id: String, _ name: String, _ color: CategoryColor = .blue)
    -> HostDefaultCategory
  {
    HostDefaultCategory(id: id, name: name, color: color)
  }

  static func user(_ id: ClipCategory.ID, _ name: String) -> ClipCategory {
    ClipCategory(id: id, name: name, position: Int(id), color: nil)
  }

  struct Row: Sendable, CustomTestStringConvertible {
    let name: String
    let defaults: [HostDefaultCategory]
    let seen: Set<String>
    let existing: [ClipCategory]
    let steps: [Step]
    var testDescription: String { name }
  }

  static let rows: [Row] = [
    Row(name: "nothing sent", defaults: [], seen: [], existing: [], steps: []),
    Row(
      name: "first start adds every default in list order",
      defaults: [host("prompts", "Prompts", .purple), host("snippets", "Snippets", .teal)],
      seen: [], existing: [],
      steps: [
        .add(host("prompts", "Prompts", .purple)), .add(host("snippets", "Snippets", .teal)),
      ]),
    Row(
      name: "new defaults go after the user's own categories",
      defaults: [host("prompts", "Prompts")], seen: [], existing: [user(1, "Work")],
      steps: [.add(host("prompts", "Prompts"))]),
    Row(
      name: "seen and still there: nothing",
      defaults: [host("prompts", "Prompts")], seen: ["prompts"], existing: [user(1, "Prompts")],
      steps: []),
    Row(
      name: "seen, the user deleted it: stays deleted",
      defaults: [host("prompts", "Prompts")], seen: ["prompts"], existing: [], steps: []),
    Row(
      name: "seen, the user renamed it: keeps the user's name",
      defaults: [host("prompts", "Prompts")], seen: ["prompts"],
      existing: [user(1, "My prompts")], steps: []),
    Row(
      name: "seen, the host renamed and recoloured it: nothing",
      defaults: [host("prompts", "AI prompts", .red)], seen: ["prompts"],
      existing: [user(1, "Prompts")], steps: []),
    Row(
      name: "a name the user has, other case: recorded, not added",
      defaults: [host("prompts", "Prompts")], seen: [], existing: [user(1, "PROMPTS")],
      steps: [.record("prompts")]),
    Row(
      name: "a name the user has, other spacing: recorded, not added",
      defaults: [host("bugs", " Bug   reports ")], seen: [], existing: [user(1, "bug reports")],
      steps: [.record("bugs")]),
    Row(
      name: "a later default added by the host: only it is added",
      defaults: [host("prompts", "Prompts"), host("links", "Links", .green)],
      seen: ["prompts"], existing: [],
      steps: [.add(host("links", "Links", .green))]),
    Row(
      name: "seen, new and taken in one list",
      defaults: [host("a", "Alpha"), host("b", "Beta"), host("c", "Gamma")], seen: ["a"],
      existing: [user(1, "gamma")],
      steps: [.add(host("b", "Beta")), .record("c")]),
    Row(
      name: "the name is cleaned as a typed name is",
      defaults: [host("bugs", "  Bug \n reports ")], seen: [], existing: [],
      steps: [.add(host("bugs", "Bug reports"))]),
    // The check refuses these lists first; the plan still never adds two
    // chips with one name or acts twice on one id.
    Row(
      name: "the same name twice in one list: the second is only recorded",
      defaults: [host("a", "Prompts"), host("b", "prompts")], seen: [], existing: [],
      steps: [.add(host("a", "Prompts")), .record("b")]),
    Row(
      name: "the same id twice in one list: the second does nothing",
      defaults: [host("a", "Prompts"), host("a", "Other")], seen: [], existing: [],
      steps: [.add(host("a", "Prompts"))]),
    Row(
      name: "a name that cannot be used: neither added nor recorded",
      defaults: [host("a", " "), host("b", String(repeating: "n", count: 33))], seen: [],
      existing: [], steps: []),
  ]

  @Test(arguments: rows)
  func eachDefaultIsAddedOnceAndNeverOverTheUsersChanges(row: Row) {
    #expect(
      DefaultCategoryPlan.steps(for: row.defaults, seen: row.seen, existing: row.existing)
        == row.steps)
  }
}
