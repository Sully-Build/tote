import Foundation
import Testing

@testable import ToteCore

/// The shelf while the notch is closed (audit finding 4). Every stored copy
/// calls `refresh()`. Before this, a refresh reloaded and rebuilt every
/// card the user had scrolled to, also while the notch was closed: with
/// 10,000 cards loaded, each copy in any app cost a main-thread hitch and
/// the loaded text was never released.
@MainActor @Suite(.timeLimit(.minutes(1))) struct ShelfClosedTests {
  let source = FakeShelfSource(ShelfModelTests.clips(ShelfModel.pageSize * 10 + 5))
  let model: ShelfModel

  init() {
    model = ShelfModel(
      source: source, now: { ShelfModelTests.now }, calendar: ShelfModelTests.calendar)
  }

  /// Opens the shelf and scrolls until 10 pages are loaded.
  private func openWithTenPages() async {
    model.opened()
    await model.settle()
    while model.cards.count < ShelfModel.pageSize * 10 {
      model.cardAppeared(model.cards.last!.id)
      await model.settle()
    }
    #expect(model.cards.count == ShelfModel.pageSize * 10)
  }

  @Test func closingDropsEveryLoadedPageButTheFirst() async {
    await openWithTenPages()
    model.closed()
    #expect(model.cards.map(\.id) == (1...Int64(ShelfModel.pageSize)).map { $0 })
  }

  /// A refresh while closed costs one page: the first page is all the
  /// shelf keeps, and unchanged cards are not built again.
  @Test func aRefreshWhileClosedReadsOnlyTheFirstPageAndBuildsNoUnchangedCard() async {
    await openWithTenPages()
    model.closed()
    let calls = source.calls.count
    let built = model.cardsBuilt
    model.refresh()
    await model.settle()
    #expect(source.calls.count == calls + 1)
    #expect(model.cards.count == ShelfModel.pageSize)
    #expect(model.cardsBuilt == built)
  }

  /// Review round 1, must-fix 2: Clear history (or a sweep) while the
  /// notch is closed. The cleared clips must not show on the next open,
  /// not even until the open's own load lands.
  @Test func clipsClearedWhileClosedDoNotShowOnTheNextOpen() async {
    await openWithTenPages()
    model.closed()
    let kept = ShelfModelTests.clip(9_000, "pinned", age: 999_999)
    source.set(clips: [kept])
    model.refresh()
    await model.settle()
    #expect(model.cards.map(\.id) == [kept.id])

    source.hold()
    model.opened()
    #expect(model.cards.map(\.id) == [kept.id])
    source.releaseAll()
    await model.settle()
    #expect(model.cards.map(\.id) == [kept.id])
  }

  /// A refresh while closed only marks the shelf stale; opening loads the
  /// newest clips, so the copy made while closed shows.
  @Test func openingAfterAClosedRefreshShowsTheNewClip() async {
    await openWithTenPages()
    model.closed()
    source.set(
      clips: ShelfModelTests.clips(ShelfModel.pageSize * 10 + 5) + [
        ShelfModelTests.clip(9_999, "new copy", age: 0)
      ])
    model.refresh()
    model.opened()
    await model.settle()
    #expect(model.cards.first?.id == 9_999)
    #expect(model.cards.count == ShelfModel.pageSize)
  }

  /// A load that was still running when the notch closed must not put the
  /// dropped pages back.
  @Test func aLoadThatAnswersAfterClosingIsDropped() async {
    await openWithTenPages()
    source.hold()
    model.refresh()
    await source.waitForHeldCalls(1)
    model.closed()
    source.releaseAll()
    await model.settle()
    #expect(model.cards.count == ShelfModel.pageSize)
  }

  /// While open, a refresh (a copy made with the shelf open) keeps every
  /// loaded card but builds again only the cards that changed.
  @Test func aRefreshWhileOpenRebuildsOnlyTheCardsThatChanged() async {
    await openWithTenPages()
    let built = model.cardsBuilt
    source.set(
      clips: ShelfModelTests.clips(ShelfModel.pageSize * 10 + 5).map { clip in
        var clip = clip
        if clip.id == 7 { clip.isFavourite = true }
        return clip
      })
    model.refresh()
    await model.settle()
    #expect(model.cards.count == ShelfModel.pageSize * 10)
    #expect(model.cards.first { $0.id == 7 }?.isFavourite == true)
    #expect(model.cardsBuilt - built == 1)
  }
}
