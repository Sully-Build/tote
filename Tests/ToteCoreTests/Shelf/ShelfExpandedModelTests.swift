import Foundation
import Testing

@testable import ToteCore

/// The expanded view in the shelf model (BUILD_PLAN S12): the size switch
/// and the keyboard in the grid. Driven by `FakeShelfSource`.
@MainActor @Suite struct ShelfExpandedModelTests {
  typealias Fixture = ShelfModelTests

  let source: FakeShelfSource
  let model: ShelfModel
  let recorder = ShelfModelTests.ActionRecorder()

  init() {
    // Seven clips copied today, 1 the newest.
    source = FakeShelfSource(Fixture.clips(7))
    model = ShelfModel(source: source, now: { Fixture.now }, calendar: Fixture.calendar)
    model.onAction = { [recorder] in recorder.actions.append($0) }
  }

  private func open(expanded: Bool = true, columns: Int = 3) async {
    model.opened()
    await model.settle()
    if expanded { model.use(.expand) }
    model.gridColumns = columns
  }

  private func key(_ key: ShelfKey, _ modifiers: ShelfModifiers = []) -> Bool {
    model.handle(ShelfKeyPress(key, modifiers: modifiers))
  }

  // MARK: size

  @Test func theExpandButtonSwitchesSizesWithoutBotheringTheHost() async {
    await open(expanded: false)
    #expect(model.size == .shelf)
    model.use(.expand)
    #expect(model.size == .expanded)
    model.use(.expand)
    #expect(model.size == .shelf)
    #expect(recorder.actions.isEmpty)
  }

  /// Quick note is a host action since S16 (`ShelfHostActionModelTests`).
  @Test func theOtherToolsStillGoToTheHost() async {
    await open(expanded: false)
    model.use(.textCapture)
    model.use(.colorPicker)
    #expect(recorder.actions == [.tool(.textCapture), .tool(.colorPicker)])
  }

  @Test func openingAgainShowsTheShelf() async {
    await open()
    #expect(model.size == .expanded)
    model.opened()
    #expect(model.size == .shelf)
  }

  @Test func switchingSizeKeepsTheSelectionAndTheSearch() async {
    await open(expanded: false)
    model.searchText = "clip"
    await model.settle()
    _ = key(.right)
    let selected = model.selection
    model.use(.expand)
    #expect(model.selection == selected)
    #expect(model.searchText == "clip")
  }

  // MARK: keyboard in the grid
  //
  //   Today  1 2 3
  //          4 5 6
  //          7

  @Test func downAndUpMoveARow() async {
    await open()
    #expect(model.selection == 1)
    #expect(key(.down))
    #expect(model.selection == 4)
    #expect(key(.down))
    #expect(model.selection == 7)
    #expect(key(.right))
    #expect(model.selection == 7)
    #expect(key(.up))
    #expect(model.selection == 4)
  }

  @Test func downIntoAShortRowLandsOnItsLastCard() async {
    await open()
    _ = key(.right)
    _ = key(.right)
    _ = key(.down)
    #expect(model.selection == 6)
    _ = key(.down)
    #expect(model.selection == 7)
  }

  @Test func upFromTheTopRowGoesToSearch() async {
    await open()
    _ = key(.right)
    #expect(key(.up))
    #expect(model.focus == .search)
    #expect(model.selection == 2)
    // Down from search comes back to the same card.
    #expect(key(.down))
    #expect(model.focus == .cards)
    #expect(model.selection == 2)
  }

  @Test func commandUpAndDownJumpToTheEnds() async {
    await open()
    _ = key(.down, .command)
    #expect(model.selection == 7)
    _ = key(.up, .command)
    #expect(model.selection == 1)
  }

  @Test func theGridFollowsTheColumnCountTheViewReports() async {
    await open(columns: 2)
    _ = key(.down)
    #expect(model.selection == 3)
    model.gridColumns = 4
    _ = key(.down)
    // 3 is in row 0 of a 4-column grid (1 2 3 4 / 5 6 7): below it is 7.
    #expect(model.selection == 7)
  }

  @Test func dayHeadersStartNewRows() async {
    // 1-4 today, 5-6 yesterday (ages in seconds before noon UTC).
    source.set(clips: [
      Fixture.clip(1, age: 60), Fixture.clip(2, age: 120), Fixture.clip(3, age: 180),
      Fixture.clip(4, age: 240), Fixture.clip(5, age: 86_400), Fixture.clip(6, age: 86_460),
    ])
    await open()
    //   Today      1 2 3
    //              4
    //   Yesterday  5 6
    _ = key(.right)
    _ = key(.down)
    #expect(model.selection == 4)
    _ = key(.down)
    #expect(model.selection == 5)
    _ = key(.right)
    _ = key(.up)
    #expect(model.selection == 4)
  }

  @Test func theShelfKeepsItsOneRowKeyboard() async {
    await open(expanded: false)
    #expect(!key(.down))
    #expect(model.selection == 1)
    #expect(key(.up))
    #expect(model.focus == .search)
  }

  @Test func movingDownNearTheEndLoadsTheNextPage() async {
    source.set(clips: Fixture.clips(ShelfModel.pageSize + 5))
    await open()
    for _ in 0..<(ShelfModel.pageSize / 3) {
      _ = key(.down)
    }
    await model.settle()
    #expect(model.cards.count == ShelfModel.pageSize + 5)
  }
}
