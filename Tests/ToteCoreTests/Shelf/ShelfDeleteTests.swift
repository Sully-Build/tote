import Foundation
import Testing

@testable import ToteCore

/// Deleting one card with Undo (R6): the card goes at once, the selection
/// moves on, a "Deleted · Undo" bar shows for `undoWindow`, Command-Z or
/// the bar's button puts the clip back, and the clip's files are purged
/// when the window ends, the notch closes, the helper exits, or a new
/// delete replaces it. Driven by `FakeShelfSource` and `FakeScheduler`.
@MainActor @Suite(.timeLimit(.minutes(1))) struct ShelfDeleteTests {
  let source = FakeShelfSource(ShelfModelTests.clips(5))
  let scheduler = FakeScheduler()
  let model: ShelfModel
  let changes = Counter()

  final class Counter {
    var count = 0
  }

  init() {
    model = ShelfModel(
      source: source, scheduler: scheduler, now: { ShelfModelTests.now },
      calendar: ShelfModelTests.calendar)
    model.onHistoryChange = { [changes] in changes.count += 1 }
  }

  private func open() async {
    model.opened()
    await model.settle()
  }

  @discardableResult
  private func key(_ key: ShelfKey, _ modifiers: ShelfModifiers = []) -> Bool {
    model.handle(ShelfKeyPress(key, modifiers: modifiers))
  }

  // MARK: deleting

  @Test func commandDeleteDeletesTheSelectedCardAndSelectsTheNext() async {
    await open()
    key(.right)
    #expect(model.selection == 2)

    #expect(key(.deleteBackward, .command))

    // At once, before the store answers.
    #expect(model.cards.map(\.id) == [1, 3, 4, 5])
    #expect(model.selection == 3)
    #expect(model.undo == ShelfUndo(clipID: 2))
    await model.settle()
    #expect(source.writes == [.deleteClip(2)])
    #expect(source.clip(2) == nil)
    #expect(changes.count == 1)
  }

  @Test func deletingTheLastCardSelectsThePreviousOne() async {
    await open()
    key(.right, .command)
    #expect(model.selection == 5)

    key(.deleteBackward, .command)

    #expect(model.cards.map(\.id) == [1, 2, 3, 4])
    #expect(model.selection == 4)
  }

  @Test(arguments: [
    (0, [1, 2, 3] as [Clip.ID], 2 as Clip.ID?), (1, [1, 2, 3], 3), (2, [1, 2, 3], 2),
    (0, [7], nil), (5, [1, 2], nil),
  ])
  func theSelectionAfterADelete(index: Int, ids: [Clip.ID], expected: Clip.ID?) {
    #expect(ShelfModel.selection(afterDeleting: index, of: ids) == expected)
  }

  @Test func deletingTheOnlyCardLeavesTheEmptyShelf() async {
    source.set(clips: [ShelfModelTests.clip(1)])
    await open()

    key(.deleteBackward, .command)
    await model.settle()

    #expect(model.cards.isEmpty)
    #expect(model.selection == nil)
    #expect(model.display == .empty)
    #expect(model.undo != nil)
  }

  @Test func plainDeleteDeletesWhenTheSearchIsEmpty() async {
    await open()

    key(.deleteBackward)

    #expect(model.cards.map(\.id) == [2, 3, 4, 5])
    #expect(model.selection == 2)
  }

  /// User decision 2: with search text, Delete edits the text and deletes
  /// no card.
  @Test func plainDeleteEditsTheSearchTextWhenThereIsSome() async {
    await open()
    key(.character("c"))
    await model.settle()
    key(.down)
    #expect(model.focus == .cards)

    key(.deleteBackward)
    await model.settle()

    #expect(model.searchText == "")
    #expect(model.undo == nil)
    #expect(source.writes.isEmpty)
    #expect(model.cards.count == 5)
  }

  @Test func commandDeleteDeletesAlsoWhileSearching() async {
    await open()
    key(.character("3"))
    await model.settle()
    #expect(model.cards.map(\.id) == [3])
    #expect(model.focus == .search)

    key(.deleteBackward, .command)
    await model.settle()

    #expect(model.searchText == "3")
    #expect(source.writes == [.deleteClip(3)])
    #expect(model.display == .noResults)
  }

  @Test func theExpandedGridDeletesTheSameWay() async {
    await open()
    model.use(.expand)
    model.gridColumns = 2
    key(.down)
    #expect(model.selection == 3)

    key(.deleteBackward)

    #expect(model.cards.map(\.id) == [1, 2, 4, 5])
    #expect(model.selection == 4)
    #expect(model.size == .expanded)
  }

  /// A held delete key deletes one card: Undo brings back only the last.
  @Test func aHeldDeleteKeyDeletesOneCard() async {
    await open()
    model.handle(ShelfKeyPress(.deleteBackward))
    model.handle(ShelfKeyPress(.deleteBackward, isRepeat: true))
    model.handle(ShelfKeyPress(.deleteBackward, isRepeat: true))
    await model.settle()

    #expect(model.cards.map(\.id) == [2, 3, 4, 5])
    #expect(source.writes == [.deleteClip(1)])
  }

  @Test func pinnedAndFavouriteCardsDeleteTheSameWay() async {
    var pinned = ShelfModelTests.clip(1)
    pinned.isPinned = true
    var favourite = ShelfModelTests.clip(2)
    favourite.isFavourite = true
    source.set(clips: [pinned, favourite, ShelfModelTests.clip(3)])
    await open()

    key(.deleteBackward, .command)
    model.finishUndo()
    await model.settle()
    key(.deleteBackward, .command)
    await model.settle()

    #expect(model.cards.map(\.id) == [3])
    #expect(source.writes == [.deleteClip(1), .purge(1), .deleteClip(2)])
  }

  /// A card the menu was opened on, not the selected one: the selection
  /// stays where it was.
  @Test func theMenuDeletesItsCardAndKeepsTheSelection() async {
    await open()
    let menu = model.menu(for: 3)
    #expect(menu?.items.suffix(2) == [.divider, .delete(title: "Delete")])

    model.choose(.delete(title: "Delete"), on: 3)

    #expect(model.cards.map(\.id) == [1, 2, 4, 5])
    #expect(model.selection == 1)
  }

  @Test func aShelfThatCannotDeleteOffersNoDelete() async {
    let model = ShelfModel(
      source: ReadOnlySource(clips: ShelfModelTests.clips(2)), scheduler: scheduler,
      now: { ShelfModelTests.now }, calendar: ShelfModelTests.calendar)
    model.opened()
    await model.settle()

    #expect(model.menu(for: 1)?.items.contains(.delete(title: "Delete")) == false)
    model.handle(ShelfKeyPress(.deleteBackward, modifiers: .command))
    #expect(model.cards.count == 2)
    #expect(model.undo == nil)
  }

  @Test func nothingIsDeletedWhileTheNoticeHidesTheCards() async {
    model.offerFirstRunNotice(ledger: ShelfNoticeTests.FakeLedger(), hostName: nil)
    await open()
    model.delete(1)
    #expect(model.notice != nil)
    key(.deleteBackward, .command)
    await model.settle()

    #expect(source.writes.isEmpty)
    #expect(model.undo == nil)
  }

  /// The first card of a day leaves: the next card of that day gets the
  /// day's title.
  @Test func deletingTheFirstCardOfADayMovesTheTitleOn() async {
    await open()
    #expect(model.entries.first?.sectionTitle != nil)
    let title = model.entries.first?.sectionTitle

    key(.deleteBackward, .command)

    #expect(model.entries.first?.id == 2)
    #expect(model.entries.first?.sectionTitle == title)
  }

  /// A load that started before the store's delete finished still has the
  /// clip; the card must not come back.
  @Test func aLoadDuringTheDeleteDoesNotBringTheCardBack() async {
    await open()
    source.holdDeletes()
    key(.deleteBackward, .command)
    await source.waitForHeldDeletes(1)

    // A new copy arrives; its load still finds the clip being deleted.
    source.set(clips: [ShelfModelTests.clip(6, age: 0)] + ShelfModelTests.clips(5))
    model.refresh()
    while model.cards.first?.id != 6 { await Task.yield() }

    #expect(model.cards.map(\.id) == [6, 2, 3, 4, 5])
    source.releaseDeletes()
    await model.settle()
    #expect(model.cards.map(\.id) == [6, 2, 3, 4, 5])
  }

  @Test func aDeleteTheStoreRefusesPutsTheCardBackWithNoBar() async {
    await open()
    source.set(failingDeletes: true)

    key(.deleteBackward, .command)
    #expect(model.undo != nil)
    await model.settle()

    #expect(model.cards.map(\.id) == [1, 2, 3, 4, 5])
    #expect(model.undo == nil)
    #expect(changes.count == 0)
    #expect(scheduler.pendingCount == 0)
  }

  // MARK: undo

  @Test func commandZPutsTheCardBackInItsPlaceAndSelectsIt() async {
    await open()
    source.add(3, to: 9)
    key(.right)
    key(.right)
    key(.deleteBackward, .command)
    await model.settle()
    #expect(model.selection == 4)

    #expect(key(.character("z"), .command))
    #expect(model.undo == nil)
    await model.settle()

    #expect(model.cards.map(\.id) == [1, 2, 3, 4, 5])
    #expect(model.selection == 3)
    #expect(source.members(of: 9) == [3])
    #expect(source.writes == [.deleteClip(3), .restore(3), .purge(3)])
    #expect(changes.count == 2)
    #expect(scheduler.pendingCount == 0)
  }

  /// Command-Z before the store's delete has finished waits for it, then
  /// puts the clip back.
  @Test func undoRightAwayWaitsForTheDeleteThenRestores() async {
    await open()
    source.holdDeletes()
    key(.deleteBackward, .command)
    model.undoDelete()
    source.releaseDeletes()
    await model.settle()

    #expect(model.cards.map(\.id) == [1, 2, 3, 4, 5])
    #expect(model.selection == 1)
    #expect(source.writes == [.deleteClip(1), .restore(1), .purge(1)])
  }

  @Test func theUndoBarGoesAfterTheWindowAndTheFilesArePurged() async {
    await open()
    key(.deleteBackward, .command)
    await model.settle()

    scheduler.advance(by: .milliseconds(4_900))
    await model.settle()
    #expect(model.undo != nil)
    #expect(source.purged.isEmpty)

    scheduler.advance(by: .milliseconds(100))
    await model.settle()
    #expect(model.undo == nil)
    #expect(source.purged == [1])

    // Nothing left to undo: Command-Z is taken (no beep) and does nothing.
    #expect(key(.character("z"), .command))
    await model.settle()
    #expect(model.cards.map(\.id) == [2, 3, 4, 5])
    #expect(source.writes == [.deleteClip(1), .purge(1)])
  }

  @Test func closingTheNotchEndsTheWindowAtOnce() async {
    await open()
    key(.deleteBackward, .command)
    await model.settle()

    model.closed()
    await model.settle()

    #expect(model.undo == nil)
    #expect(source.purged == [1])
    #expect(scheduler.pendingCount == 0)
    await open()
    #expect(model.cards.map(\.id) == [2, 3, 4, 5])
    #expect(model.undo == nil)
  }

  @Test func aNewDeleteEndsTheOldWindowAndUndoesOnlyItself() async {
    await open()
    key(.deleteBackward, .command)
    await model.settle()
    key(.deleteBackward, .command)
    await model.settle()
    #expect(model.undo == ShelfUndo(clipID: 2))
    #expect(source.purged == [1])

    key(.character("z"), .command)
    await model.settle()

    #expect(model.cards.map(\.id) == [2, 3, 4, 5])
    #expect(model.selection == 2)
    #expect(scheduler.pendingCount == 0)
  }

  /// The helper is exiting: no task would run, so the purge runs now.
  @Test func finishingNowPurgesWithoutATask() async {
    await open()
    key(.deleteBackward, .command)
    await model.settle()

    model.finishUndoNow()

    #expect(source.purged == [1])
    #expect(model.undo == nil)
  }

  @Test func theBarHasItsWords() {
    let undo = ShelfUndo(clipID: 1)
    #expect([undo.message, undo.button, undo.shortcut] == ["Deleted", "Undo", "⌘Z"])
  }
}

/// A source with no delete, like a shelf with no store behind it.
private final class ReadOnlySource: ShelfSource {
  let clips: [Clip]
  init(clips: [Clip]) { self.clips = clips }

  func page(_ query: SearchQuery, limit: Int, after cursor: SearchCursor?) async throws
    -> ShelfPage
  {
    ShelfPage(items: clips.map { ShelfItem(clip: $0) }, next: nil)
  }
  // One page holds every clip, so a refresh never checks ids (R14d).
  func ids(_ query: SearchQuery, after cursor: SearchCursor, through end: SearchCursor?)
    async throws -> [Clip.ID]
  { [] }
  func items(_ ids: [Clip.ID]) async throws -> [ShelfItem] {
    clips.filter { ids.contains($0.id) }.map { ShelfItem(clip: $0) }
  }
  func newest(limit: Int) async throws -> [Clip.ID] { clips.map(\.id) }
  func categories() async throws -> [ClipCategory] { [] }
  func setFavourite(_ favourite: Bool, clipID: Clip.ID) async throws {}
  func setPinned(_ pinned: Bool, clipID: Clip.ID) async throws {}
  func createCategory(name: String, color: CategoryColor?) async throws -> ClipCategory {
    ClipCategory(id: 1, name: name, position: 0, color: color)
  }
  func renameCategory(id: ClipCategory.ID, to name: String) async throws {}
  func setCategoryColor(id: ClipCategory.ID, _ color: CategoryColor?) async throws {}
  func deleteCategory(id: ClipCategory.ID) async throws {}
  func setMember(_ member: Bool, clipID: Clip.ID, categoryID: ClipCategory.ID) async throws {}
}
