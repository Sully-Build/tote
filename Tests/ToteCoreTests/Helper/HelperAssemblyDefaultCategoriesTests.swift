import Foundation
import Testing

@testable import ToteCore

/// R5: the host's default categories reach the live store and the shelf.
extension HelperAssemblyTests {
  func setDefaults(_ categories: [P.DefaultCategory], id: String = "d1") throws {
    sink.send(
      assembly.session.receive(
        try line(
          .defaultCategoriesSet(P.DefaultCategoriesSetMessage(id: id, categories: categories)))))
  }

  static let hostDefaults = [
    P.DefaultCategory(id: "prompts", name: "Prompts", color: .purple),
    P.DefaultCategory(id: "snippets", name: "Snippets", color: .teal),
  ]

  @Test func defaultCategoriesAreAddedToTheStoreAndShownOnTheShelf() async throws {
    let shelf = await openShelf()
    #expect(shelf.categories.isEmpty)

    try setDefaults(Self.hostDefaults)
    await shelf.settle()

    #expect(
      sink.sent.last
        == .defaultCategories(
          P.DefaultCategoriesMessage(replyTo: "d1", added: ["prompts", "snippets"])))
    #expect(shelf.categories.map(\.name) == ["Prompts", "Snippets"])
    #expect(shelf.categories.map(\.color) == [.purple, .teal])
  }

  /// After a helper restart the client sends the same list again.
  @Test func theSameDefaultsAfterARestartAddNothing() throws {
    try setDefaults(Self.hostDefaults)
    try rig.store.deleteCategory(id: try #require(try rig.store.categories().first).id)

    try setDefaults(Self.hostDefaults, id: "d2")

    #expect(
      sink.sent.last == .defaultCategories(P.DefaultCategoriesMessage(replyTo: "d2", added: [])))
    #expect(try rig.store.categories().map(\.name) == ["Snippets"])
  }

  @Test func withoutAStoreDefaultCategoriesFailWithAnError() throws {
    let bare = Self.assemble(
      store: nil, pipeline: nil, paste: paste, folder: nil, registrar: FakeHotkeyRegistrar(),
      logs: logs, later: later, toolBox: ToolBox())
    let sink = FakeSink()
    bare.output = sink

    sink.send(
      bare.session.receive(
        try line(
          .defaultCategoriesSet(
            P.DefaultCategoriesSetMessage(id: "d9", categories: Self.hostDefaults)))))

    #expect(
      sink.errors == [
        P.ErrorEventMessage(code: .internal, message: "no clip history is open", replyTo: "d9")
      ])
  }
}
