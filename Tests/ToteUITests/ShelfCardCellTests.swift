import Foundation
import Testing

@testable import ToteCore
@testable import ToteUI

/// Each button on a card reaches its own model intent (R1 review 1). The
/// views cannot be clicked in a test, so this presses the card view's
/// closures as the buttons do. Without it, a host button wired to the
/// preview, or the eye and star swapped, passed every test.
@MainActor @Suite struct ShelfCardCellTests {
  /// The S10 fixtures, recording each favourite write.
  final class Source: ShelfSource, @unchecked Sendable {
    let base = StaticShelfSource(ShelfFixtures.items)
    private let lock = NSLock()
    private var favouriteWrites: [Clip.ID] = []
    var favourites: [Clip.ID] { lock.withLock { favouriteWrites } }

    func page(_ query: SearchQuery, limit: Int, after cursor: SearchCursor?) async throws
      -> ShelfPage
    { try await base.page(query, limit: limit, after: cursor) }
    func newest(limit: Int) async throws -> [Clip.ID] { try await base.newest(limit: limit) }
    func categories() async throws -> [ClipCategory] { [] }
    func setFavourite(_ favourite: Bool, clipID: Clip.ID) async throws {
      lock.withLock { favouriteWrites.append(clipID) }
    }
    func setPinned(_ pinned: Bool, clipID: Clip.ID) async throws {}
    func createCategory(name: String, color: CategoryColor?) async throws -> ClipCategory {
      ClipCategory(id: 999, name: name, position: 999, color: color)
    }
    func renameCategory(id: ClipCategory.ID, to name: String) async throws {}
    func setCategoryColor(id: ClipCategory.ID, _ color: CategoryColor?) async throws {}
    func deleteCategory(id: ClipCategory.ID) async throws {}
    func setMember(_ member: Bool, clipID: Clip.ID, categoryID: ClipCategory.ID) async throws {}
  }

  final class Recorder { var actions: [ShelfAction] = [] }

  let source = Source()
  let recorder = Recorder()
  let model: ShelfModel

  init() {
    model = ShelfModel(source: source, now: { ShelfFixtures.now }, calendar: ShelfFixtures.calendar)
    model.onAction = { [recorder] in recorder.actions.append($0) }
  }

  /// The text card (id 2), with one host button and one menu-only action.
  private func cell() async throws -> ShelfCardCell {
    model.hostActions = [HostButtonSnapshotTests.chat, HostButtonSnapshotTests.quickNote]
    model.opened()
    await model.settle()
    let card = try #require(model.entries.first { $0.id == 2 }?.card)
    return ShelfCardCell(model: model, card: card, resources: ShelfFixtures.resources)
  }

  @Test func aHostButtonSendsItsActionWithThisCard() async throws {
    let view = try await cell().cardView
    #expect(view.hostButtons.map(\.id) == ["send-to-chat"])
    view.onHostButton("send-to-chat")
    #expect(recorder.actions == [.host(actionID: "send-to-chat", clipID: 2)])
    #expect(model.previewed == nil)
    #expect(source.favourites.isEmpty)
  }

  @Test func aPickInTheSendMenuSendsItsActionWithThisCard() async throws {
    let view = try await cell().cardView
    view.onPick("quick-note")
    #expect(recorder.actions == [.host(actionID: "quick-note", clipID: 2)])
  }

  @Test func theEyeOpensThePreviewOfThisCard() async throws {
    let view = try await cell().cardView
    view.onPreview()
    #expect(model.previewed == 2)
    #expect(recorder.actions.isEmpty)
    await model.settle()
    #expect(source.favourites.isEmpty)
  }

  @Test func theStarMarksThisCardAsAFavourite() async throws {
    let view = try await cell().cardView
    view.onFavourite()
    await model.settle()
    #expect(source.favourites == [2])
    #expect(model.previewed == nil)
    #expect(recorder.actions.isEmpty)
  }
}
