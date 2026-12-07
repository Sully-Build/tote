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
    func ids(_ query: SearchQuery, after cursor: SearchCursor, through end: SearchCursor?)
      async throws -> [Clip.ID]
    { try await base.ids(query, after: cursor, through: end) }
    func items(_ ids: [Clip.ID]) async throws -> [ShelfItem] { try await base.items(ids) }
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

  // MARK: the three dots (R3)

  /// The three dots open this card's menu, the very one its right click
  /// opens (R4a: Tote's own menu, built from `ShelfCardMenu`). Opening it
  /// sends nothing, previews nothing and writes nothing.
  @Test func theThreeDotsOpenThisCardsMenu() async throws {
    let cell = try await cell()
    model.hover(2, inside: true)
    let view = cell.cardView
    #expect(view.showsMore)
    let menu = try #require(view.moreMenu)
    #expect(menu.id == 2)
    #expect(menu.model === model)
    #expect(cell.cardMenu.id == menu.id && cell.cardMenu.model === menu.model)
    // The button's menu is the opener it holds; open it as the button does.
    MoreButton(menu: menu).menu.open()
    #expect(model.cardMenu?.clipID == 2)
    #expect(model.cardMenu?.anchor == .moreButton)
    #expect(model.cardMenu?.state.menu == model.menu(for: 2)?.toteMenu)
    // The right click on the same card opens the same menu.
    let threeDots = model.cardMenu?.state.menu
    model.closeCardMenu()
    #expect(model.rightClick(at: CGPoint(x: 1, y: 2)))
    #expect(model.cardMenu?.state.menu == threeDots)
    #expect(recorder.actions.isEmpty)
    #expect(model.previewed == nil)
    await model.settle()
    #expect(source.favourites.isEmpty)
  }

  /// Keyboard only: the selected card shows the three dots, the other
  /// buttons stay hover only.
  @Test func theSelectedCardShowsTheThreeDotsWithoutHover() async throws {
    _ = try await cell()
    let selected = try #require(model.selection)
    let card = try #require(model.entries.first { $0.id == selected }?.card)
    let view = ShelfCardCell(model: model, card: card, resources: ShelfFixtures.resources).cardView
    #expect(view.showsMore)
    #expect(!view.showsButtons)
    #expect(view.moreMenu?.id == selected)
  }

  /// S16's send menu is gone from the row, so its actions must be in the
  /// three-dot menu: the card button's action and the menu-only one.
  @Test func theThreeDotMenuListsEveryHostActionOfThisCard() async throws {
    let view = try await cell().cardView
    let menu = try #require(view.moreMenu.flatMap { $0.model.menu(for: $0.id) })
    let listed = menu.items.compactMap { item -> ShelfHostAction.ID? in
      if case .host(let action) = item { action.id } else { nil }
    }
    #expect(listed == ["send-to-chat", "quick-note"])
  }

  /// A pick in the three-dot menu takes the right click's path: the menu
  /// row runs `model.choose` with the menu's card.
  @Test func aPickInTheThreeDotMenuSendsItsActionWithThisCard() async throws {
    let menu = try #require(try await cell().cardView.moreMenu)
    menu.open()
    // Send to chat, Quick note: the second row.
    model.handleBeforeText(ShelfKeyPress(.down))
    model.handleBeforeText(ShelfKeyPress(.down))
    model.handleBeforeText(ShelfKeyPress(.enter))
    #expect(recorder.actions == [.host(actionID: "quick-note", clipID: 2)])
    #expect(model.cardMenu == nil)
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

  /// Item R13: a tag label filters the shelf by its tag, as typing the
  /// filter does, and does nothing else: no paste, no copy, no preview, no
  /// menu, no write.
  @Test func aTagLabelFiltersTheShelfAndNothingElse() async throws {
    model.settings.clickAction = .paste
    model.settings.canPaste = true
    let view = try await cell().cardView
    view.onTag(.stackTrace)
    await model.settle()
    #expect(model.searchText == "@stacktrace")
    #expect(recorder.actions.isEmpty)
    #expect(model.previewed == nil)
    #expect(model.cardMenu == nil)
    #expect(source.favourites.isEmpty)
  }
}
