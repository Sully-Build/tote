import Foundation
import Testing

@testable import ToteCore

/// The shelf state the view draws (BUILD_PLAN S10): loading, ordering,
/// sections, selection, keyboard, click, hover, chips, search as you type.
/// Driven by `FakeShelfSource`; no store, no clipboard, no window.
@MainActor @Suite(.timeLimit(.minutes(1))) struct ShelfModelTests {
  nonisolated static let now = ShelfTimeTests.now
  static var calendar: Calendar { ShelfTimeTests.calendar }

  /// Clip `id` copied `age` seconds before now.
  static func clip(
    _ id: Clip.ID, _ text: String = "", kind: ClipKind = .text, age: TimeInterval? = nil,
    favourite: Bool = false
  ) -> Clip {
    Clip(
      id: id, contentHash: "h\(id)", kind: kind, text: text.isEmpty ? "clip \(id)" : text,
      ocrText: nil, sourceApp: nil, sourceAppName: nil,
      copiedAt: now.addingTimeInterval(-(age ?? TimeInterval(id * 60))), isPinned: false,
      isFavourite: favourite, isScreenshot: false)
  }

  /// Clips 1...count, 1 the newest.
  static func clips(_ count: Int) -> [Clip] {
    (1...count).map { clip(Clip.ID($0)) }
  }

  let source: FakeShelfSource
  let model: ShelfModel
  var actions: [ShelfAction] { recorder.actions }
  let recorder = ActionRecorder()

  init() {
    source = FakeShelfSource(Self.clips(5))
    model = ShelfModel(source: source, now: { Self.now }, calendar: Self.calendar)
    model.onAction = { [recorder] in recorder.actions.append($0) }
  }

  final class ActionRecorder {
    var actions: [ShelfAction] = []
  }

  private func open() async {
    model.opened()
    await model.settle()
  }

  /// Waits until `condition` holds, woken by Observation, with no clock and
  /// no yield count (ENV-8 review 1). The suite's time limit is the hang
  /// limit.
  private func waitUntil(_ condition: @escaping @MainActor () -> Bool) async {
    await untilObserved(condition)
    #expect(condition())
  }

  private func key(_ key: ShelfKey, _ modifiers: ShelfModifiers = []) -> Bool {
    model.handle(ShelfKeyPress(key, modifiers: modifiers))
  }

  // MARK: loading and order

  @Test func itShowsLoadingUntilTheFirstPageArrives() async {
    source.hold()
    model.opened()
    #expect(model.display == .loading)
    await source.waitForHeldCalls(1)
    source.releaseAll()
    await model.settle()
    #expect(model.display == .cards)
  }

  @Test func cardsAreNewestFirstWithTheFirstSelected() async {
    await open()
    #expect(model.cards.map(\.id) == [1, 2, 3, 4, 5])
    #expect(model.selection == 1)
    #expect(model.focus == .cards)
    #expect(model.isSelected(1))
    #expect(!model.isSelected(2))
  }

  @Test func theNewestTenOfTheHistoryGetBadgesEvenWhenFiltered() async {
    source.set(clips: Self.clips(12) + [Self.clip(13, "needle", age: 13 * 60)])
    await open()
    #expect(model.cards.prefix(3).map(\.shortcut) == ["^⌘1", "^⌘2", "^⌘3"])
    #expect(model.cards[9].shortcut == "^⌘0")
    #expect(model.cards[10].shortcut == nil)

    model.searchText = "clip 2"
    await model.settle()
    // "clip 2" matches clip 2 and clip 12; clip 2 keeps its own badge.
    #expect(model.cards.map(\.id) == [2, 12])
    #expect(model.cards.map(\.shortcut) == ["^⌘2", nil])
  }

  @Test func aSectionHeaderStartsEachDay() async {
    source.set(clips: [
      Self.clip(1, age: 60),
      Self.clip(2, age: 3_600),
      Self.clip(3, age: 86_400),
      Self.clip(4, age: 90_000),
      Self.clip(5, age: 40 * 86_400),
    ])
    await open()
    #expect(model.entries.map(\.card.id) == [1, 2, 3, 4, 5])
    #expect(model.entries.map(\.sectionTitle) == ["Today", nil, "Yesterday", nil, "Older"])
  }

  @Test func anEmptyHistoryIsEmptyAndAFailedLoadSaysSo() async {
    source.set(clips: [])
    await open()
    #expect(model.display == .empty)
    #expect(model.selection == nil)

    model.searchText = "x"
    await model.settle()
    #expect(model.display == .noResults)

    source.set(failing: true)
    model.searchText = ""
    await model.settle()
    #expect(model.display == .failed)
  }

  @Test func aFilterWithNoMatchesSaysNoResultsNotEmpty() async {
    await open()
    model.tap(.favourites)
    await model.settle()
    #expect(model.cards.isEmpty)
    #expect(model.display == .noResults)
  }

  @Test func cardsStayWhileTheNextSearchLoads() async {
    await open()
    source.hold()
    model.searchText = "clip"
    await source.waitForHeldCalls(1)
    #expect(model.display == .cards)
    #expect(model.cards.count == 5)
    source.releaseAll()
    await model.settle()
  }

  // MARK: search as you type

  @Test func typingSearchesAndSelectsTheBestMatch() async {
    await open()
    _ = key(.right)
    _ = key(.right)
    #expect(model.selection == 3)

    model.searchText = "clip 4"
    await model.settle()
    #expect(model.cards.map(\.id) == [4])
    #expect(model.selection == 4)
    #expect(source.queries.last == SearchQuery(terms: ["clip", "4"]))
  }

  @Test func anOldSearchAnsweringLateIsDropped() async {
    await open()
    source.hold()
    model.searchText = "clip"
    model.searchText = "clip 3"
    await source.waitForHeldCalls(2)
    // The newer search answers first, then the older one.
    source.release(SearchQuery(terms: ["clip", "3"]))
    await waitUntil { model.cards.map(\.id) == [3] }
    source.release(SearchQuery(terms: ["clip"]))
    await model.settle()
    #expect(model.cards.map(\.id) == [3])
  }

  @Test func openingAgainClearsTheSearchAndSelectsTheNewest() async {
    await open()
    model.searchText = "clip 4"
    await model.settle()
    model.perform(.focusSearch(typing: nil))
    model.opened()
    await model.settle()
    #expect(model.searchText == "")
    #expect(model.cards.count == 5)
    #expect(model.selection == 1)
    #expect(model.focus == .cards)
  }

  // MARK: keyboard

  @Test func arrowsMoveAndStopAtTheEnds() async {
    await open()
    #expect(key(.left))
    #expect(model.selection == 1)
    _ = key(.right)
    _ = key(.right)
    #expect(model.selection == 3)
    _ = key(.right, .command)
    #expect(model.selection == 5)
    _ = key(.right)
    #expect(model.selection == 5)
    _ = key(.left, .command)
    #expect(model.selection == 1)
  }

  @Test func enterPastesAndCopiesWhenPasteIsNotAllowed() async {
    await open()
    _ = key(.right)
    #expect(key(.enter))
    #expect(actions == [.paste(2)])

    model.settings.canPaste = false
    _ = key(.enter)
    #expect(actions == [.paste(2), .copy(2)])
  }

  @Test func commandCCopiesTheSelectedCard() async {
    await open()
    _ = key(.character("c"), .command)
    #expect(actions == [.copy(1)])
  }

  @Test func typingInTheRowMovesToSearchWithTheKey() async {
    await open()
    #expect(key(.character("c")))
    #expect(model.focus == .search)
    #expect(model.searchText == "c")
    // In the search field the text field types, not the shelf.
    #expect(!key(.character("l")))
    model.searchText += "l"
    #expect(key(.down))
    #expect(model.focus == .cards)
    _ = key(.deleteBackward)
    #expect(model.searchText == "c")
    #expect(model.focus == .search)
  }

  @Test func enterInSearchPastesTheBestMatch() async {
    await open()
    _ = key(.character("4"))
    await model.settle()
    _ = key(.enter)
    #expect(actions == [.paste(4)])
  }

  @Test func keysWithNoCardsDoNothing() async {
    source.set(clips: [])
    await open()
    _ = key(.enter)
    _ = key(.right)
    _ = key(.space)
    _ = key(.character("c"), .command)
    #expect(actions.isEmpty)
    #expect(model.selection == nil)
    #expect(model.previewed == nil)
  }

  @Test func keysTheShelfDoesNotUseAreNotHandled() async {
    await open()
    #expect(!key(.character("v"), .command))
    #expect(!key(.escape))
  }

  // MARK: preview

  @Test func spaceTogglesThePreviewAndItFollowsTheSelection() async {
    await open()
    _ = key(.space)
    #expect(model.previewed == 1)
    _ = key(.right)
    #expect(model.previewed == 2)
    _ = key(.space)
    #expect(model.previewed == nil)
    _ = key(.right)
    #expect(model.previewed == nil)
  }

  @Test func anOpenPreviewFollowsTheBestMatchOfANewSearch() async {
    await open()
    _ = key(.space)
    model.searchText = "clip 4"
    await model.settle()
    #expect(model.selection == 4)
    #expect(model.previewed == 4)
    // A search with no match closes it.
    model.searchText = "zebra"
    await model.settle()
    #expect(model.previewed == nil)
  }

  @Test func thePreviewButtonSelectsAndPreviewsThatCard() async {
    await open()
    model.togglePreview(of: 4)
    #expect(model.selection == 4)
    #expect(model.previewed == 4)
    model.togglePreview(of: 4)
    #expect(model.previewed == nil)
  }

  // MARK: click and hover

  @Test func aClickFollowsTheClickSetting() async {
    await open()
    model.click(3)
    #expect(model.selection == 3)
    model.settings.clickAction = .copy
    model.click(2)
    model.settings.clickAction = .paste
    model.settings.canPaste = false
    model.click(4)
    #expect(actions == [.paste(3), .copy(2), .copy(4)])
  }

  @Test func hoverShowsTheCardButtonsOnlyOnThatCard() async {
    await open()
    model.hover(2, inside: true)
    #expect(model.showsButtons(on: 2))
    #expect(!model.showsButtons(on: 1))
    model.hover(3, inside: true)
    // Leaving a card the pointer already left does not clear the new one.
    model.hover(2, inside: false)
    #expect(model.showsButtons(on: 3))
    model.hover(3, inside: false)
    #expect(!model.showsButtons(on: 3))
  }

  @Test func theStarTogglesTheFavouriteAndKeepsTheSelection() async {
    await open()
    _ = key(.right, .command)
    model.toggleFavourite(2)
    await model.settle()
    #expect(model.cards.first { $0.id == 2 }?.isFavourite == true)
    #expect(model.selection == 5)
    model.toggleFavourite(2)
    await model.settle()
    #expect(model.cards.first { $0.id == 2 }?.isFavourite == false)
  }

  // MARK: chips and tools

  @Test func chipsFilterAndASecondTapGoesBackToAll() async {
    source.set(clips: [
      Self.clip(1), Self.clip(2, favourite: true), Self.clip(3, kind: .link),
    ])
    source.set(categories: [ClipCategory(id: 7, name: "Snippets", position: 0)])
    source.add(3, to: 7)
    await open()
    #expect(
      model.chips == ShelfChip.row(categories: [ClipCategory(id: 7, name: "Snippets", position: 0)])
    )
    #expect(model.filter == .all)

    model.tap(.favourites)
    await model.settle()
    #expect(model.cards.map(\.id) == [2])
    #expect(model.selection == 2)

    model.tap(.category(id: 7, name: "Snippets"))
    await model.settle()
    #expect(model.cards.map(\.id) == [3])

    model.tap(.category(id: 7, name: "Snippets"))
    await model.settle()
    #expect(model.filter == .all)
    #expect(model.cards.count == 3)

    model.pick(kind: .link)
    await model.settle()
    #expect(model.filter == .kind(.link))
    #expect(model.cards.map(\.id) == [3])
    model.pick(kind: nil)
    await model.settle()
    #expect(model.filter == .all)
  }

  @Test func aChipAndSearchThatCannotBothHoldDoNotAskTheStore() async {
    await open()
    model.pick(kind: .link)
    await model.settle()
    let asked = source.queries.count
    model.searchText = "@image"
    await model.settle()
    #expect(source.queries.count == asked)
    #expect(model.cards.isEmpty)
    #expect(model.display == .noResults)
  }

  @Test func aDeletedCategoryFallsBackToAll() async {
    source.set(categories: [ClipCategory(id: 7, name: "Snippets", position: 0)])
    await open()
    model.tap(.category(id: 7, name: "Snippets"))
    await model.settle()
    source.set(categories: [])
    model.refresh()
    await model.settle()
    #expect(model.filter == .all)
    #expect(model.cards.count == 5)
  }

  /// Since S12 the shelf handles expand and "+" itself
  /// (`ShelfExpandedModelTests`, `ShelfCategoryModelTests`); quick note is
  /// a host action since S16 (`ShelfHostActionModelTests`).
  @Test func toolsGoToTheHost() async {
    await open()
    model.use(.textCapture)
    model.tap(.types)
    #expect(actions == [.tool(.textCapture)])
  }

  // MARK: pages

  @Test func theNextPageLoadsWhenTheEndComesNear() async {
    source.set(clips: Self.clips(ShelfModel.pageSize + 5))
    await open()
    #expect(model.cards.count == ShelfModel.pageSize)

    model.cardAppeared(model.cards[10].id)
    await model.settle()
    #expect(model.cards.count == ShelfModel.pageSize)

    model.cardAppeared(model.cards[ShelfModel.pageSize - ShelfModel.loadMoreDistance].id)
    await model.settle()
    #expect(model.cards.count == ShelfModel.pageSize + 5)
    #expect(model.cards.map(\.id) == (1...Int64(ShelfModel.pageSize + 5)).map { $0 })
  }

  /// S18: a page load builds only the new page's cards. Rebuilding every
  /// card before it made each page at card 9,900 cost 10,000 card builds
  /// on the main actor (177 ms measured), and scrolling to the end of a
  /// 10,000-clip history took 15 s. The cards already shown stay as they
  /// were built (their age text too), so a rebuild shows here at once.
  @Test func aPageLoadBuildsOnlyTheNewCards() async {
    let times = TimeBox(Self.now)
    let model = ShelfModel(source: source, now: { times.now }, calendar: Self.calendar)
    source.set(clips: Self.clips(ShelfModel.pageSize + 5))
    model.opened()
    await model.settle()
    let before = model.entries

    let later = Self.now.addingTimeInterval(3 * 3_600)
    times.now = later
    model.cardAppeared(model.cards[ShelfModel.pageSize - 1].id)
    await model.settle()

    #expect(model.entries.count == ShelfModel.pageSize + 5)
    #expect(Array(model.entries.prefix(ShelfModel.pageSize)) == before)
    // The new cards are built at the new time, in the same day section.
    #expect(
      model.entries.last?.card.age
        == ShelfCard(
          ShelfItem(clip: Self.clip(Int64(ShelfModel.pageSize + 5))), now: later, slot: nil
        ).age)
    #expect(model.entries.dropFirst().allSatisfy { $0.sectionTitle == nil })
  }

  /// A clock a test sets by hand.
  final class TimeBox: @unchecked Sendable {
    var now: Date
    init(_ now: Date) { self.now = now }
  }

  /// A page that starts a new day gets that day's header; one that goes on
  /// with the last day of the cards before it does not.
  @Test func aLoadedPageContinuesOrStartsADaySection() async {
    let page = ShelfModel.pageSize
    // The first page and 2 more are today; the last 3 are older.
    source.set(
      clips: (1...Int64(page + 5)).map { id in
        Self.clip(id, age: id <= Int64(page + 2) ? TimeInterval(id) : 3 * 86_400 + TimeInterval(id))
      })
    await open()
    model.cardAppeared(model.cards[page - 1].id)
    await model.settle()

    let titles = model.entries.map(\.sectionTitle)
    #expect(titles.compactMap { $0 }.count == 2)
    #expect(titles[page] == nil && titles[page + 1] == nil)
    #expect(titles[page + 2] != nil)
  }

  /// 130 clips, two pages (120 cards) loaded.
  private func openWithTwoPages() async {
    source.set(clips: Self.clips(130))
    await open()
    model.cardAppeared(model.cards[55].id)
    await model.settle()
    #expect(model.cards.count == 120)
  }

  private func expectNoGap() {
    let ids = model.cards.map(\.id)
    #expect(ids == (1...Int64(ids.count)).map { $0 }, "cards must be 1...n with no gap")
  }

  /// Review round 1, finding 1: a page load asked for while a reload is
  /// in flight must not page the new query with the old cursor.
  ///
  /// Deterministic, no held calls: the reload and the page-load request
  /// happen in one synchronous step, before any task runs. If the model
  /// starts that page load, its call reaches the source during `settle()`
  /// every time, and the cursor check below sees it.
  private func expectNoPagingWithTheOldCursor(after change: () -> Void) async {
    await openWithTwoPages()
    let before = source.calls.count
    change()
    model.cardAppeared(model.cards[115].id)
    await model.settle()
    let cursors = source.calls.dropFirst(before).map(\.cursor)
    #expect(cursors.allSatisfy { $0 == nil }, "a page call used the old query's cursor")
    expectNoGap()
    // Paging on from the end still works, with the new cursor.
    model.cardAppeared(model.cards.last!.id)
    await model.settle()
    expectNoGap()
  }

  @Test func aRefreshDuringAPageLoadLosesNoCards() async {
    await expectNoPagingWithTheOldCursor { model.refresh() }
    #expect(model.cards.count == 130)
  }

  @Test func aNewSearchNeverPagesWithTheOldCursor() async {
    await expectNoPagingWithTheOldCursor { model.searchText = "clip" }
    #expect(model.cards.count == 120)
  }

  /// Review round 1, finding 3: W1 refreshes after every copy; a refresh
  /// must not drop the pages the user scrolled to, or the selection jumps.
  @Test func aRefreshKeepsEveryLoadedCardAndTheSelection() async {
    await openWithTwoPages()
    model.click(100)
    model.refresh()
    await model.settle()
    #expect(model.cards.count == 120)
    #expect(model.selection == 100)
    expectNoGap()
  }

  /// A page load that answers after a new search started is dropped.
  @Test func aPageLoadThatAnswersAfterANewSearchIsDropped() async {
    source.set(clips: Self.clips(ShelfModel.pageSize + 5))
    await open()
    source.hold()
    model.cardAppeared(model.cards[ShelfModel.pageSize - 1].id)
    await source.waitForHeldCalls(1)
    model.searchText = "clip 3"
    await source.waitForHeldCalls(2)
    // The new search answers first; then the old page load.
    source.release(SearchQuery(terms: ["clip", "3"]))
    await waitUntil { model.cards.first?.id == 3 }
    source.releaseAll()
    await model.settle()
    // Only the matches of "clip 3"; the old page (61-65, no filter) is gone.
    let matches = (1...Int64(ShelfModel.pageSize + 5)).filter { "\($0)".contains("3") }
    #expect(model.cards.map(\.id) == matches)
  }

  @Test func movingTheSelectionNearTheEndLoadsTheNextPageToo() async {
    source.set(clips: Self.clips(ShelfModel.pageSize + 1))
    await open()
    _ = key(.right, .command)
    await model.settle()
    #expect(model.cards.count == ShelfModel.pageSize + 1)
  }

  /// Worst case (AGENTS.md testing rules): a full page of clips whose
  /// text is as big as a copy can be. Building the cards reads only a
  /// prefix of each text, so the page costs the same as a page of short
  /// clips. Timed on the plain function, not through the model: the model
  /// awaits the main actor, which other tests keep busy when the suite runs
  /// in parallel.
  @Test func aPageOfHugeClipsBuildsItsCardsInBoundedTime() {
    let huge = String(repeating: "x", count: 2_000_000)
    let items = (1...Int64(ShelfModel.pageSize)).map {
      ShelfItem(clip: Self.clip($0, huge + "\($0)"))
    }
    let entries = expectWithinBudget(.milliseconds(500)) {
      ShelfModel.entries(for: items, slots: [:], now: Self.now, calendar: Self.calendar)
    }
    #expect(entries.count == ShelfModel.pageSize)
  }
}
