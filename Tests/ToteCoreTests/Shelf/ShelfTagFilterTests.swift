import Foundation
import Testing

@testable import ToteCore

/// A click on a card's tag label (item R13) filters the shelf to that tag
/// exactly as typing its `@` filter does: the search box shows the filter,
/// the shelf searches again, and nothing is pasted, copied or opened.
@MainActor @Suite struct ShelfTagFilterTests {
  final class ActionRecorder { var actions: [ShelfAction] = [] }

  let source = FakeShelfSource(ShelfModelTests.clips(5))
  let recorder = ActionRecorder()
  let model: ShelfModel

  init() {
    model = ShelfModel(
      source: source, now: { ShelfModelTests.now }, calendar: ShelfModelTests.calendar)
    model.onAction = { [recorder] in recorder.actions.append($0) }
  }

  private func open() async {
    model.opened()
    await model.settle()
  }

  @Test func aLabelClickSearchesForItsTag() async {
    await open()
    model.filterByTag(.stackTrace)
    await model.settle()
    #expect(model.searchText == "@stacktrace")
    #expect(source.queries.last?.tags == [.stackTrace])
    // The same query typing the filter sends.
    #expect(source.queries.last == model.filter.query(searchText: "@stacktrace"))
  }

  @Test func aLabelClickNeverPastesCopiesOrOpensAMenu() async {
    model.settings.clickAction = .paste
    model.settings.canPaste = true
    await open()
    model.filterByTag(.error)
    await model.settle()
    #expect(recorder.actions.isEmpty)
    #expect(model.cardMenu == nil)
    #expect(model.controlMenu == nil)
    #expect(model.previewed == nil)
  }

  /// Decision 4 (review round 1, finding 1): a click moves no focus. From
  /// the cards, Enter and the arrows go on working on the filtered cards;
  /// from the search field, typing goes on there.
  @Test(arguments: [ShelfFocus.cards, .search])
  func aLabelClickLeavesFocusWhereItWas(_ focus: ShelfFocus) async {
    await open()
    model.focus = focus
    model.filterByTag(.error)
    await model.settle()
    #expect(model.searchText == "@error")
    #expect(model.focus == focus)
  }

  @Test func aLabelClickKeepsTheSearchInProgressAndTheChip() async {
    await open()
    model.tap(.favourites)
    model.searchText = "timeout"
    await model.settle()
    model.filterByTag(.error)
    await model.settle()
    #expect(model.searchText == "timeout @error")
    #expect(model.filter == .favourites)
    let query = source.queries.last
    #expect(query?.terms == ["timeout"])
    #expect(query?.tags == [.error])
    #expect(query?.favouritesOnly == true)
  }

  @Test func clearingTheSearchShowsEveryCardAgain() async {
    await open()
    let all = model.cards.map(\.id)
    model.filterByTag(.error)
    await model.settle()
    model.searchText = ""
    await model.settle()
    #expect(source.queries.last?.tags == [])
    #expect(model.cards.map(\.id) == all)
  }

  /// The next open starts with an empty search box, as after typing.
  @Test func theNextOpenForgetsTheTagFilter() async {
    await open()
    model.filterByTag(.terminalOutput)
    await model.settle()
    model.closed()
    await open()
    #expect(model.searchText == "")
    #expect(source.queries.last?.tags == [])
  }

  /// Kind tags have no label, so nothing can ask for them; if something
  /// did, the search box stays as it is.
  @Test func aTagWithoutALabelChangesNothing() async {
    await open()
    let queries = source.queries.count
    model.filterByTag(.json)
    await model.settle()
    #expect(model.searchText == "")
    #expect(source.queries.count == queries)
  }
}
