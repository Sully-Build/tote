import Foundation
import Testing

@testable import ToteCore

/// The preview panel's state as the shelf drives it: it opens on Space or
/// the eye button, loads the clip's details lazily, follows the selection,
/// drops late answers, and moves the clip between categories (BUILD_PLAN
/// S11). Driven by fakes; no store, no window.
@MainActor @Suite(.timeLimit(.minutes(1))) struct ShelfPreviewModelTests {
  static let categories = [
    ClipCategory(id: 10, name: "Brand", position: 0),
    ClipCategory(id: 11, name: "Replies", position: 1),
  ]

  static func detail(_ text: String, categories: Set<ClipCategory.ID> = []) -> ClipPreviewDetail {
    ClipPreviewDetail(
      text: text, textLength: text.unicodeScalars.count, categoryIDs: categories)
  }

  let shelfSource = FakeShelfSource(ShelfModelTests.clips(5), categories: categories)
  let previewSource = FakePreviewSource(
    Dictionary(uniqueKeysWithValues: (1...5).map { (Clip.ID($0), detail("clip \($0)")) }))
  let model: ShelfModel

  init() {
    model = ShelfModel(
      source: shelfSource, preview: previewSource, now: { ShelfModelTests.now },
      calendar: ShelfModelTests.calendar)
  }

  private func open() async {
    model.opened()
    await model.settle()
  }

  private func space() {
    model.handle(ShelfKeyPress(.space))
  }

  @Test func thePanelIsHiddenUntilAPreviewOpens() async {
    await open()
    #expect(model.preview.state == nil)
    #expect(previewSource.calls.isEmpty)
  }

  @Test func spaceShowsTheCardAtOnceAndItsDetailsWhenTheyArrive() async {
    await open()
    previewSource.hold()
    space()
    #expect(model.preview.state?.id == 1)
    #expect(model.preview.state?.typeTitle == "Text")
    #expect(model.preview.state?.body == .loading)
    await previewSource.waitForHeldCalls(1)
    previewSource.releaseAll()
    await model.settle()
    #expect(model.preview.state?.body == .text("clip 1"))
    #expect(model.preview.state?.details == [PreviewDetailRow(label: "Characters", value: "6")])
  }

  @Test func thePanelFollowsTheSelectionAndClosesWithSpace() async {
    await open()
    space()
    model.handle(ShelfKeyPress(.right))
    await model.settle()
    #expect(model.preview.state?.body == .text("clip 2"))
    // Two loads may reach the source in either order: the model promises
    // which clip is shown, not an order between loads. A stale load is
    // dropped (`detailsOfACardAlreadyLeftAreDropped`).
    #expect(previewSource.calls.sorted() == [1, 2])
    space()
    #expect(model.preview.state == nil)
  }

  /// Arrowing fast: the details of a card the user already left must not
  /// replace the details of the card under the panel now.
  @Test func detailsOfACardAlreadyLeftAreDropped() async {
    await open()
    previewSource.hold()
    space()
    model.handle(ShelfKeyPress(.right))
    await previewSource.waitForHeldCalls(2)
    previewSource.release(2)
    await waitUntil { model.preview.state?.body == .text("clip 2") }
    previewSource.release(1)
    await model.settle()
    #expect(model.preview.state?.id == 2)
    #expect(model.preview.state?.body == .text("clip 2"))
  }

  @Test func aLateAnswerAfterClosingDoesNotReopen() async {
    await open()
    previewSource.hold()
    space()
    await previewSource.waitForHeldCalls(1)
    space()
    previewSource.releaseAll()
    await model.settle()
    #expect(model.preview.state == nil)
  }

  @Test func aFailedLoadShowsFailed() async {
    await open()
    previewSource.set(failing: true)
    space()
    await model.settle()
    #expect(model.preview.state?.body == .failed)
    #expect(model.preview.state?.canMoveToCategory == false)
  }

  @Test func aShelfRefreshKeepsTheLoadedDetails() async {
    await open()
    space()
    await model.settle()
    model.refresh()
    await model.settle()
    #expect(previewSource.calls == [1])
    #expect(model.preview.state?.body == .text("clip 1"))
  }

  @Test func openingTheShelfAgainClosesThePanel() async {
    await open()
    space()
    await model.settle()
    await open()
    #expect(model.preview.state == nil)
  }

  @Test func theMenuListsCategoriesWithTheClipsOwnMarked() async {
    await open()
    model.togglePreview(of: 3)
    await model.settle()
    #expect(
      model.preview.state?.categories == [
        PreviewCategory(id: 10, name: "Brand", isMember: false),
        PreviewCategory(id: 11, name: "Replies", isMember: false),
      ])
    #expect(model.preview.state?.canMoveToCategory == true)
  }

  @Test func pickingACategoryPutsTheClipInItAndReloadsTheShelf() async {
    await open()
    space()
    await model.settle()
    let shelfLoads = shelfSource.queries.count
    model.preview.toggleCategory(11)
    await model.settle()
    #expect(previewSource.writes.map(\.category) == [11])
    #expect(previewSource.writes.map(\.member) == [true])
    #expect(previewSource.writes.map(\.clip) == [1])
    #expect(model.preview.state?.categories.map(\.isMember) == [false, true])
    // A shelf filtered by that category must show the clip now.
    #expect(shelfSource.queries.count > shelfLoads)

    model.preview.toggleCategory(11)
    await model.settle()
    #expect(previewSource.writes.map(\.member) == [true, false])
    #expect(model.preview.state?.categories.map(\.isMember) == [false, false])
  }

  @Test func noCategoryWriteBeforeTheClipsCategoriesAreKnown() async {
    await open()
    previewSource.hold()
    space()
    model.preview.toggleCategory(10)
    previewSource.releaseAll()
    await model.settle()
    #expect(previewSource.writes.isEmpty)
  }

  @Test func aFailedCategoryWriteLeavesTheMarksAsTheyWere() async {
    await open()
    space()
    await model.settle()
    previewSource.set(failing: true)
    model.preview.toggleCategory(10)
    await model.settle()
    #expect(model.preview.state?.categories.map(\.isMember) == [false, false])
  }

  @Test func aShelfSourceWithoutPreviewDetailsShowsFailed() async {
    let model = ShelfModel(
      source: shelfSource, now: { ShelfModelTests.now }, calendar: ShelfModelTests.calendar)
    model.opened()
    await model.settle()
    model.handle(ShelfKeyPress(.space))
    await model.settle()
    #expect(model.preview.state?.body == .failed)
  }

  /// Waits until `condition` holds, woken by Observation, with no clock and
  /// no yield count (ENV-8 review 1). The suite's time limit is the hang
  /// limit.
  private func waitUntil(_ condition: @escaping @MainActor () -> Bool) async {
    await untilObserved(condition)
    #expect(condition())
  }
}
