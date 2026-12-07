import Foundation
import Testing

@testable import ToteCore

/// R14d: a store change (a copy, a sweep, a delete, a favourite) while the
/// user has scrolled far reads only the first page again. The cards
/// further down are checked by id against the store and keep their place
/// and their identity; a clip that is gone leaves, a clip put back comes
/// in, and paging on from the end goes on as before. Read counts, not
/// time: the fake counts every clip it hands out with its text.
@MainActor @Suite(.timeLimit(.minutes(1))) struct ShelfRefreshTests {
  static let page = ShelfModel.pageSize
  let source = FakeShelfSource()
  let scheduler = FakeScheduler()
  let times: ShelfModelTests.TimeBox
  let model: ShelfModel

  init() {
    let times = ShelfModelTests.TimeBox(ShelfModelTests.now)
    self.times = times
    model = ShelfModel(
      source: source, scheduler: scheduler, now: { times.now },
      calendar: ShelfModelTests.calendar)
  }

  /// Clip `id` copied `age` seconds before the tests' now (default
  /// `id` minutes), so clip 1 is the newest.
  static func clip(_ id: Clip.ID, age: TimeInterval? = nil, favourite: Bool = false) -> Clip {
    ShelfModelTests.clip(id, age: age, favourite: favourite)
  }

  static func clips(_ count: Int, favourite: (Clip.ID) -> Bool = { _ in false }) -> [Clip] {
    (1...Int64(count)).map { clip($0, favourite: favourite($0)) }
  }

  /// Opens the shelf and loads pages until `loaded` cards show.
  private func open(_ clips: [Clip], loaded: Int) async {
    source.set(clips: clips)
    model.opened()
    await model.settle()
    await load(loaded)
  }

  private func load(_ count: Int) async {
    while model.cards.count < count, model.next != nil {
      model.cardAppeared(model.cards[model.cards.count - 1].id)
      await model.settle()
    }
    #expect(model.cards.count == count)
  }

  private func scrollToTheEnd() async {
    while model.next != nil {
      model.cardAppeared(model.cards[model.cards.count - 1].id)
      await model.settle()
    }
  }

  private func refresh() async {
    model.refresh()
    await model.settle()
  }

  private func card(_ id: Clip.ID) -> ShelfCard? {
    model.entries.first { $0.id == id }?.card
  }

  /// Cards that were loaded before and are still further down than the
  /// first page are the same values as before: not rebuilt, not moved
  /// out of order.
  private func expectTheCardsFurtherDownKept(_ before: [ShelfEntry], except: Set<Clip.ID> = []) {
    let old = Dictionary(uniqueKeysWithValues: before.map { ($0.id, $0.card) })
    for entry in model.entries.dropFirst(Self.page) where !except.contains(entry.id) {
      if let card = old[entry.id] { #expect(entry.card == card, "card \(entry.id) was rebuilt") }
    }
  }

  // MARK: the proof

  /// The user's case (R14c's numbers: each copy reloaded all 10,000
  /// cards, about 80 MB of peak). A copy now reads one page of clips with
  /// their text; the 9,940 cards further down are checked by id only and
  /// stay as they were built.
  @Test func aCopyWithTenThousandCardsLoadedReadsOnlyOnePage() async {
    await open(Self.clips(10_000), loaded: 10_000)
    #expect(model.next == nil)
    let before = model.entries
    let read = source.itemsRead
    let built = model.cardsBuilt

    source.changeClips { $0.append(Self.clip(10_001, age: 0)) }
    await refresh()

    #expect(source.itemsRead - read == Self.page)
    #expect(model.cardsBuilt - built <= Self.page)
    #expect(model.cards.count == 10_001)
    #expect(model.cards.first?.id == 10_001)
    #expect(model.cards.dropFirst().map(\.id) == before.map(\.id))
    #expect(Array(model.entries.dropFirst(Self.page + 1)) == Array(before.dropFirst(Self.page)))
    #expect(model.next == nil)
  }

  /// With one page loaded a refresh is the old one: one page, no id check.
  @Test func withOnePageLoadedARefreshReadsThePageAndNoIDs() async {
    await open(Self.clips(300), loaded: Self.page)
    let read = source.itemsRead
    source.changeClips { $0.append(Self.clip(301, age: 0)) }
    await refresh()
    #expect(source.itemsRead - read == Self.page)
    #expect(source.idsRead == 0)
    #expect(model.cards.map(\.id) == [301] + (1...Int64(Self.page - 1)).map { $0 })
  }

  // MARK: store changes from outside the shelf

  enum Change: String, CaseIterable, CustomTestStringConvertible {
    case newCopy
    case copyAgainOfACardFarDown
    case sweepOfTheOldest
    case deletesFarDown
    case deleteOnTheFirstPage
    case clearHistoryKeepsFavourites
    case hundredNewCopies

    var testDescription: String { rawValue }

    @MainActor func apply(to clips: inout [Clip]) {
      switch self {
      case .newCopy:
        clips.append(ShelfRefreshTests.clip(301, age: 0))
      case .copyAgainOfACardFarDown:
        if let index = clips.firstIndex(where: { $0.id == 200 }) {
          clips[index].copiedAt = ShelfModelTests.now
        }
      case .sweepOfTheOldest:
        clips.removeAll { $0.id > 230 }
      case .deletesFarDown:
        clips.removeAll { [61, 150, 239].contains($0.id) }
      case .deleteOnTheFirstPage:
        clips.removeAll { $0.id == 5 }
      case .clearHistoryKeepsFavourites:
        clips.removeAll { !$0.isFavourite }
      case .hundredNewCopies:
        // All newer than clip 1 (60 s old): 60 fill the first page, 40
        // fall between it and the loaded cards.
        clips += (301...400).map { ShelfRefreshTests.clip($0, age: Double(401 - $0) * 0.5) }
      }
    }

    /// Clips read with their text beyond the first page: only the 40 new
    /// clips that are not on the first page and were never loaded.
    var extraReads: Int { self == .hundredNewCopies ? 40 : 0 }
  }

  /// After any store change the shelf shows exactly the clips that match,
  /// down to where the user had scrolled (no gap, nothing twice, nothing
  /// deleted), reading one page plus only the clips it never had. Paging
  /// on from there reaches the end with every clip.
  @Test(arguments: Change.allCases) func aStoreChangeKeepsTheScrolledCards(_ change: Change) async {
    await open(Self.clips(300) { $0 == 100 || $0 == 200 }, loaded: 240)
    let last = try! #require(source.clip(240))
    let before = model.entries
    let read = source.itemsRead

    source.changeClips(change.apply)
    await refresh()

    let expected = source.ordered().filter { ($0.copiedAt, $0.id) >= (last.copiedAt, last.id) }
    #expect(model.cards.map(\.id) == expected.map(\.id))
    let firstPage = min(Self.page, source.ordered().count)
    #expect(source.itemsRead - read == firstPage + change.extraReads)
    // Clip 200 is copied again in one case; the badge cards lose their
    // badge to new copies in another.
    let badged = before.filter { $0.card.shortcut != nil }.map(\.id)
    expectTheCardsFurtherDownKept(before, except: Set(badged + [200]))

    await scrollToTheEnd()
    #expect(model.cards.map(\.id) == source.ordered().map(\.id))
  }

  /// R6's rule (a delete keeps the cards) for store changes: the selected
  /// card and the card under the pointer stay, far down the grid.
  @Test func aCopyKeepsTheSelectionAndTheHoverFarDown() async {
    await open(Self.clips(300), loaded: 240)
    model.click(200)
    model.hover(210, inside: true)
    let selected = card(200)

    source.changeClips { $0.append(Self.clip(301, age: 0)) }
    await refresh()

    #expect(model.selection == 200)
    #expect(model.hovered == 210)
    #expect(card(200) == selected)
    #expect(model.cards.count == 241)
  }

  /// More new clips than a page between two refreshes: the shelf does not
  /// read them all; it starts again from the first page (as a new search
  /// does), and paging on still shows every clip once.
  @Test func moreNewClipsThanAPageStartAgainFromTheFirstPage() async {
    await open(Self.clips(300), loaded: 240)
    let read = source.itemsRead
    source.changeClips { clips in
      clips += (301...500).map { Self.clip($0, age: Double(501 - $0) * 0.25) }
    }
    await refresh()
    #expect(source.itemsRead - read == Self.page)
    #expect(model.cards.map(\.id) == source.ordered().prefix(Self.page).map(\.id))
    await scrollToTheEnd()
    #expect(model.cards.map(\.id) == source.ordered().map(\.id))
  }

  /// Time moves on between two refreshes: a card far down shows its new
  /// age ("2 days ago") without being read again.
  @Test func aCardFarDownGetsItsNewAgeWithoutARead() async {
    await open(Self.clips(300), loaded: 240)
    let later = ShelfModelTests.now.addingTimeInterval(2 * 86_400)
    times.now = later
    let read = source.itemsRead
    await refresh()
    #expect(source.itemsRead - read == Self.page)
    for id: Clip.ID in [61, 150, 240] {
      let fresh = ShelfCard(ShelfItem(clip: Self.clip(id)), now: later, slot: nil)
      #expect(card(id)?.age == fresh.age)
      #expect(card(id) == fresh)
    }
  }

  // MARK: changes the shelf makes

  /// The star on a card far down: that one clip is read again, nothing
  /// else beyond the first page.
  @Test func aFavouriteFarDownShowsWithOneMoreRead() async {
    await open(Self.clips(300), loaded: 240)
    let read = source.itemsRead
    model.toggleFavourite(200)
    await model.settle()
    #expect(card(200)?.isFavourite == true)
    #expect(source.itemsRead - read == Self.page + 1)
  }

  enum Write: String, CaseIterable, CustomTestStringConvertible {
    case star, pin, categoryFromTheCardMenu, newCategoryFromTheCard, categoryFromThePreview
    var testDescription: String { rawValue }
  }

  /// Every write the shelf makes to one clip reads that clip again, even
  /// far down the grid, and nothing else beyond the first page.
  @Test(arguments: Write.allCases) func aWriteReadsItsCardAgainFarDown(_ write: Write) async {
    source.set(categories: [ClipCategory(id: 1, name: "Work", position: 0, color: nil)])
    let previews = FakePreviewSource([
      200: ClipPreviewDetail(text: "clip 200", textLength: 8, categoryIDs: [])
    ])
    let model = ShelfModel(
      source: source, preview: previews, scheduler: scheduler, now: { ShelfModelTests.now },
      calendar: ShelfModelTests.calendar)
    source.set(clips: Self.clips(300))
    model.opened()
    await model.settle()
    while model.cards.count < 240 {
      model.cardAppeared(model.cards[model.cards.count - 1].id)
      await model.settle()
    }
    let read = source.itemsRead

    switch write {
    case .star: model.toggleFavourite(200)
    case .pin: model.togglePin(200)
    case .categoryFromTheCardMenu: model.toggle(category: 1, for: 200)
    case .newCategoryFromTheCard:
      model.newCategory(adding: 200)
      model.setEditorName("Later")
      model.saveEditor()
    case .categoryFromThePreview:
      model.togglePreview(of: 200)
      await model.settle()
      model.preview.toggleCategory(1)
    }
    await model.settle()

    #expect(source.itemsRead - read == Self.page + 1)
    let card = model.entries.first { $0.id == 200 }?.card
    switch write {
    case .star: #expect(card?.isFavourite == true)
    case .pin: #expect(card?.isPinned == true)
    case .categoryFromTheCardMenu: #expect(card?.categoryIDs == [1])
    case .newCategoryFromTheCard: #expect(card?.categoryIDs.count == 1)
    // The preview writes through its own source; the shelf's read is what
    // this checks.
    case .categoryFromThePreview: break
    }
  }

  /// A clip the shelf changed is read again even when a newer refresh
  /// replaced the one that would have read it (a copy right after the
  /// star).
  @Test func aChangedCardIsReadEvenWhenANewerRefreshReplacesItsOwn() async {
    await open(Self.clips(300), loaded: 240)
    source.changeClips { clips in
      if let index = clips.firstIndex(where: { $0.id == 200 }) { clips[index].isFavourite = true }
    }
    model.refresh(changed: [200])
    model.refresh()
    await model.settle()
    #expect(card(200)?.isFavourite == true)
  }

  /// R6: Undo of a card far down puts it back in its place, selected,
  /// with one more read.
  @Test func undoOfACardFarDownPutsItBackInItsPlace() async {
    await open(Self.clips(300), loaded: 240)
    model.delete(200)
    await model.settle()
    #expect(card(200) == nil)
    let read = source.itemsRead
    model.undoDelete()
    await model.settle()
    #expect(model.cards.map(\.id) == (1...240).map { Clip.ID($0) })
    #expect(model.selection == 200)
    #expect(source.itemsRead - read == Self.page + 1)
  }

  /// R14d review 1, finding 1: the card leaves at once but the store's
  /// delete runs later. A copy's refresh in between still finds the clip
  /// in the store's ids; the card must not come back.
  @Test func aCardWhoseDeleteIsStillRunningDoesNotComeBackOnACopy() async {
    await open(Self.clips(300), loaded: 240)
    source.holdDeletes()
    model.delete(200)
    await source.waitForHeldDeletes(1)
    source.changeClips { $0.append(Self.clip(301, age: 0)) }
    model.refresh()
    await untilObserved { model.cards.first?.id == 301 }
    #expect(source.clip(200) != nil, "the store has not deleted it yet")
    #expect(card(200) == nil)
    #expect(model.cards.count == 240)
    source.releaseDeletes()
    await model.settle()
    #expect(card(200) == nil)
  }

  /// The same race, later: the delete lands while a refresh is reading a
  /// card the shelf had starred. The store (its delete still running)
  /// hands the clip back; the merge must leave it out (mutation K1).
  @Test func aCardDeletedWhileItIsReadAgainDoesNotComeBack() async {
    await open(Self.clips(300), loaded: 240)
    source.changeClips { clips in
      if let index = clips.firstIndex(where: { $0.id == 200 }) { clips[index].isFavourite = true }
      clips.append(Self.clip(301, age: 0))
    }
    source.holdItems()
    model.refresh(changed: [200])
    await source.waitForHeldItems(1)
    source.holdDeletes()
    model.delete(200)
    await source.waitForHeldDeletes(1)
    source.releaseItems()
    await untilObserved { model.cards.first?.id == 301 }
    #expect(card(200) == nil)
    source.releaseDeletes()
    await model.settle()
    #expect(card(200) == nil)
  }

  /// R6: Undo after the same content was copied again in the window puts
  /// the star back on the new copy (another id, at the top), and the old
  /// card stays away.
  @Test func undoOntoTheSameContentCopiedAgainMarksTheNewCopy() async {
    await open(Self.clips(300) { $0 == 200 }, loaded: 240)
    model.delete(200)
    await model.settle()
    var again = Self.clip(301, age: 0)
    again.contentHash = "h200"
    source.changeClips { $0.append(again) }
    model.refresh()
    await model.settle()
    #expect(card(301)?.isFavourite == false)

    model.undoDelete()
    await model.settle()
    #expect(card(301)?.isFavourite == true)
    #expect(card(200) == nil)
    #expect(model.selection == 301)
    #expect(model.cards.first?.id == 301)
  }

  /// A deleted category leaves the cards far down without a read.
  @Test func aDeletedCategoryLeavesTheCardsFarDown() async {
    source.set(categories: [ClipCategory(id: 1, name: "Work", position: 0, color: nil)])
    source.add(200, to: 1)
    await open(Self.clips(300), loaded: 240)
    #expect(card(200)?.categoryIDs == [1])
    try? await source.deleteCategory(id: 1)
    let read = source.itemsRead
    await refresh()
    #expect(card(200)?.categoryIDs == [])
    #expect(source.itemsRead - read == Self.page)
  }

  // MARK: a filter or search in progress

  /// R13 / S10: with the favourites chip on, a copy that is not a
  /// favourite does not show, and a star taken off a card far down takes
  /// the card away, each with one page read.
  @Test func aFilterInProgressStaysTrue() async {
    source.set(clips: Self.clips(300) { $0 % 2 == 0 })
    model.opened()
    await model.settle()
    model.tap(.favourites)
    await model.settle()
    await load(120)
    let before = model.entries

    var read = source.itemsRead
    source.changeClips { $0.append(Self.clip(301, age: 0)) }
    await refresh()
    #expect(model.cards.map(\.id) == before.map(\.id))
    #expect(source.itemsRead - read == Self.page)

    read = source.itemsRead
    model.toggleFavourite(200)
    await model.settle()
    #expect(model.cards.map(\.id) == before.map(\.id).filter { $0 != 200 })
    #expect(source.itemsRead - read == Self.page)
    expectTheCardsFurtherDownKept(before)
  }

  /// A search typed far down the grid: a copy that matches shows first,
  /// the matches further down stay, and paging on finds the rest.
  @Test func aSearchInProgressStaysTrue() async {
    let query = SearchQuery(terms: ["clip", "1"])
    await open(Self.clips(300), loaded: Self.page)
    model.searchText = "clip 1"
    await model.settle()
    await load(120)
    let last = try! #require(source.ordered(query).dropFirst(119).first)
    let read = source.itemsRead
    // "clip 301" matches too ("1"); a text that does not match is left out.
    source.changeClips { $0.append(Self.clip(301, age: 0)) }
    source.changeClips { $0.append(ShelfModelTests.clip(302, "clip 1 new", age: 0)) }
    source.changeClips { $0.append(ShelfModelTests.clip(303, "other", age: 0)) }
    await refresh()
    #expect(
      model.cards.map(\.id)
        == source.ordered(query).filter { ($0.copiedAt, $0.id) >= (last.copiedAt, last.id) }
        .map(\.id))
    #expect(model.cards.first?.id == 302)
    #expect(source.itemsRead - read == Self.page)
    await scrollToTheEnd()
    #expect(model.cards.map(\.id) == source.ordered(query).map(\.id))
  }
}
