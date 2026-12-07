import CoreGraphics
import Foundation
import Testing

@testable import ToteCore

/// R4b review round 1 fixes: every moved menu opens on the press with
/// hold, drag, release (R7's rule); each menu button stays lit while its
/// menu is open and a second press on it closes the menu; the types menu
/// ticks the kind that filters the cards; the preview's "…" menu lines up
/// its right edge; a chip that goes clears the chip hover.
@MainActor @Suite struct ControlMenuPressTests {
  typealias Base = ControlMenuModelTests

  let source = FakeShelfSource(
    [
      ShelfModelTests.clip(1, "a note"),
      ShelfModelTests.clip(2, kind: .image),
    ],
    categories: [Base.brand, Base.replies])
  let previewSource = FakePreviewSource([
    1: ClipPreviewDetail(text: "a note", textLength: 6, categoryIDs: [7]),
    2: ClipPreviewDetail(text: nil, textLength: 0, categoryIDs: []),
  ])
  let model: ShelfModel
  let recorder = ShelfModelTests.ActionRecorder()
  let scheduler = FakeScheduler()

  init() {
    model = ShelfModel(
      source: source, preview: previewSource, now: { ShelfModelTests.now },
      calendar: ShelfModelTests.calendar)
    model.onAction = { [recorder] in recorder.actions.append($0) }
    model.menuScheduler = scheduler
  }

  private func open() async {
    model.hostActions = Base.actions
    model.opened()
    await model.settle()
  }

  private func preview() async {
    await open()
    model.togglePreview(of: 1)
    await model.settle()
  }

  /// The control the press went down on, 60 x 28 pt.
  static let button = CGRect(x: 400, y: 800, width: 60, height: 28)
  static let press = CGPoint(x: 420, y: 814)

  /// Lays the open menu out under the button, as the view does, and
  /// returns the centre of each row.
  @discardableResult
  private func layOut() -> [CGPoint] {
    let levels = model.openMenu?.levels ?? []
    let frames = ToteMenuLayout.frames(
      of: levels, widths: [200], anchor: Self.button,
      screen: CGRect(x: 0, y: 0, width: 1512, height: 982),
      alignment: model.openMenu?.alignment ?? .leading)
    model.setOpenMenuFrames(frames)
    let kinds = levels.first?.rows.map(\.kind) ?? []
    return ToteMenuLayout.rowFrames(kinds, in: frames.first ?? .zero).map {
      CGPoint(x: $0.midX, y: $0.midY)
    }
  }

  // MARK: hold, drag, release (R7) on each moved menu

  @Test func theTypesChipOpensOnThePress() async {
    await open()
    #expect(model.pressControl(.types, at: Self.press))
    #expect(model.controlMenu?.owner == .types)
    #expect(model.controlMenu?.anchor == .control)
    #expect(scheduler.pendingCount == 1)
    // A quick click only opens it.
    layOut()
    model.menuPointerUp(at: Self.press)
    #expect(model.controlMenu != nil)
    #expect(model.filter == .all)
    #expect(scheduler.pendingCount == 0)
  }

  /// Pressed, dragged onto Images, released: Images filters the cards.
  @Test func theTypesChipDraggedOntoARowPicksIt() async {
    await open()
    model.pressControl(.types, at: Self.press)
    let rows = layOut()
    model.menuPointerMoved(to: rows[4])
    model.menuPointerUp(at: rows[4])
    #expect(model.filter == .kind(.image))
    #expect(model.controlMenu == nil)
  }

  /// Held past `holdToPick`, then released over a row: it picks.
  @Test func thePreviewActionsHeldAndReleasedPick() async {
    await preview()
    #expect(model.pressControl(.previewActions(1), at: Self.press))
    let rows = layOut()
    scheduler.advance(by: ToteMenuTiming.holdToPick)
    model.menuPointerUp(at: rows[0])
    #expect(recorder.actions == [.host(actionID: "c", clipID: 1)])
    #expect(model.controlMenu == nil)
  }

  /// The hold timer of a control's press runs on the shelf's clock: a
  /// menu pushed over its own button (kept on a small screen) has a row
  /// under the press point; a release there picks only after the hold.
  @Test func theHoldTimerOfAControlPressRuns() async {
    await open()
    model.pressControl(.types, at: Self.press)
    let height = ToteMenuMetrics.height(of: model.openMenu?.levels.first?.rows.map(\.kind) ?? [])
    // The menu laid over the button: "Text" (5 + 24 + 11 + 12 pt from the
    // top) under the press point.
    let frame = CGRect(x: 380, y: Self.press.y + 52 - height, width: 200, height: height)
    model.setOpenMenuFrames([frame])
    model.menuPointerUp(at: Self.press)
    #expect(model.controlMenu != nil)
    #expect(model.filter == .all)
    model.closeControlMenu()

    model.menuPointerDown(at: Self.press)
    model.pressControl(.types, at: Self.press)
    model.setOpenMenuFrames([frame])
    scheduler.advance(by: ToteMenuTiming.holdToPick)
    model.menuPointerUp(at: Self.press)
    #expect(model.filter == .kind(.text))
  }

  @Test func thePreviewCategoriesDraggedOntoARowPick() async {
    await preview()
    #expect(model.pressControl(.previewCategories(1), at: Self.press))
    let rows = layOut()
    model.menuPointerMoved(to: rows[1])
    model.menuPointerUp(at: rows[1])
    await model.settle()
    #expect(previewSource.writes.map(\.category) == [8])
  }

  /// A right click on a category chip, dragged onto Delete…, released.
  @Test func aCategoryChipRightClickDraggedPicks() async {
    await open()
    model.hoverChip(.category(id: 7, name: "Brand"), inside: true)
    #expect(model.rightClick(at: Self.press))
    #expect(scheduler.pendingCount == 1)
    let rows = layOut()
    model.menuPointerMoved(to: rows[1])
    model.menuPointerUp(at: rows[1])
    #expect(model.editor?.isConfirmingDelete == true)
  }

  /// A plain press on a category chip filters; it has no press menu. A
  /// press on a control that does nothing now opens nothing and goes on.
  @Test(arguments: [ControlMenu.Owner.category(7), .previewActions(2), .previewCategories(2)])
  func aPressThatOpensNothingGoesOn(_ owner: ControlMenu.Owner) async {
    await preview()
    #expect(!model.pressControl(owner, at: Self.press))
    #expect(model.openMenu == nil)
  }

  @Test func closingStopsTheHoldTimer() async {
    await open()
    model.pressControl(.types, at: Self.press)
    #expect(scheduler.pendingCount == 1)
    model.closeControlMenu()
    #expect(scheduler.pendingCount == 0)
  }

  // MARK: the button stays lit; a second press closes

  @Test func theButtonThatOpenedTheMenuIsLit() async {
    await preview()
    model.pressControl(.types, at: Self.press)
    #expect(model.openMenuButton == .control(.types))
    model.pressControl(.previewActions(1), at: Self.press)
    #expect(model.openMenuButton == .control(.previewActions(1)))
    model.pressMoreButton(on: 1, at: Self.press)
    #expect(model.openMenuButton == .moreButton(1))
    // A right click opens at the pointer: no button is lit.
    model.hover(2, inside: true)
    model.rightClick(at: Self.press)
    #expect(model.openMenuButton == nil)
    model.hover(2, inside: false)
    model.hoverChip(.category(id: 7, name: "Brand"), inside: true)
    model.rightClick(at: Self.press)
    #expect(model.openMenuButton == nil)
    model.closeControlMenu()
    #expect(model.openMenuButton == nil)
  }

  /// macOS pull-down: a second press on the button closes its menu. The
  /// monitor sees the press first (it closes the menu as a press outside);
  /// the button's press then opens nothing. The press after that opens it
  /// again.
  @Test func aSecondPressOnTheSameControlClosesItsMenu() async {
    await open()
    model.pressControl(.types, at: Self.press)
    layOut()
    model.menuPointerUp(at: Self.press)
    model.menuPointerDown(at: Self.press)
    #expect(model.controlMenu == nil)
    #expect(model.pressControl(.types, at: Self.press))
    #expect(model.controlMenu == nil)
    model.menuPointerUp(at: Self.press)
    model.menuPointerDown(at: Self.press)
    #expect(model.pressControl(.types, at: Self.press))
    #expect(model.controlMenu?.owner == .types)
  }

  @Test func aSecondPressOnTheSameThreeDotsClosesTheirMenu() async {
    await open()
    model.hover(1, inside: true)
    model.pressMoreButton(on: 1, at: Self.press)
    model.menuPointerUp(at: Self.press)
    model.menuPointerDown(at: Self.press)
    #expect(model.cardMenu == nil)
    #expect(model.pressMoreButton(on: 1, at: Self.press))
    #expect(model.cardMenu == nil)
    model.menuPointerDown(at: Self.press)
    #expect(model.pressMoreButton(on: 1, at: Self.press))
    #expect(model.cardMenu?.clipID == 1)
  }

  /// The press that closed one control's menu opens another control's.
  @Test func aPressOnAnotherControlOpensItsMenu() async {
    await preview()
    model.pressControl(.types, at: Self.press)
    model.menuPointerUp(at: Self.press)
    model.menuPointerDown(at: CGPoint(x: 1000, y: 700))
    #expect(model.pressControl(.previewActions(1), at: CGPoint(x: 1000, y: 700)))
    #expect(model.controlMenu?.owner == .previewActions(1))
    model.menuPointerUp(at: Self.press)
    model.menuPointerDown(at: CGPoint(x: 1000, y: 700))
    model.hover(1, inside: true)
    #expect(model.pressMoreButton(on: 1, at: Self.press))
    #expect(model.cardMenu?.clipID == 1)
  }

  /// A press elsewhere in between forgets which menu the earlier press
  /// closed.
  @Test func aPressElsewhereForgetsTheClosedMenu() async {
    await open()
    model.pressControl(.types, at: Self.press)
    model.menuPointerUp(at: Self.press)
    model.menuPointerDown(at: Self.press)
    model.menuPointerDown(at: CGPoint(x: 1000, y: 100))
    #expect(model.pressControl(.types, at: Self.press))
    #expect(model.controlMenu?.owner == .types)
  }

  /// A menu closed by Esc or a pick is not "closed by a press": the next
  /// press on its button opens it.
  @Test func aMenuClosedByEscOpensOnTheNextPress() async {
    await open()
    model.pressControl(.types, at: Self.press)
    model.handleBeforeText(ShelfKeyPress(.escape))
    model.menuPointerDown(at: Self.press)
    #expect(model.pressControl(.types, at: Self.press))
    #expect(model.controlMenu?.owner == .types)
  }

  /// The three dots stay while their menu is open, so the lit button is
  /// there, also when the pointer left the card for the menu.
  @Test func theDotsStayWhileTheirMenuIsOpen() async throws {
    await open()
    let card = try #require(model.entries.map(\.id).first { $0 != model.selection })
    model.hover(card, inside: true)
    model.pressMoreButton(on: card, at: Self.press)
    model.hover(card, inside: false)
    #expect(model.showsMoreButton(on: card))
    model.closeCardMenu()
    #expect(!model.showsMoreButton(on: card))
  }

  // MARK: the types menu ticks the kind (user decision, FINAL)

  @Test func theTypesMenuTicksTheKindThatFilters() async throws {
    await open()
    model.openControlMenu(.types, at: .control)
    #expect(model.controlMenu?.state.menu.items.allSatisfy { !$0.isChecked } == true)
    model.perform(.kind(.link))
    model.openControlMenu(.types, at: .control)
    let items = try #require(model.controlMenu?.state.menu.items)
    #expect(items.filter(\.isChecked).map(\.title) == ["Links"])
    #expect(items == ControlMenu.types(checking: .link).items)
  }

  @Test(arguments: [ClipKind?.none] + ClipKind.allCases.map(Optional.some))
  func theTypesDefinitionTicksOnlyItsKind(_ kind: ClipKind?) {
    let items = ControlMenu.types(checking: kind).items
    #expect(items.map(\.isChecked) == items.map { $0.kind == .action(.kind(kind)) && kind != nil })
  }

  // MARK: the preview's "…" lines up its right edge

  @Test(arguments: [
    (ControlMenu.Owner.previewActions(1), ToteMenuAlignment.trailing),
    (.previewCategories(1), .leading), (.types, .leading), (.category(7), .leading),
  ])
  func eachMenuLinesUpItsEdge(_ owner: ControlMenu.Owner, _ alignment: ToteMenuAlignment) async {
    await preview()
    model.openControlMenu(owner, at: .control)
    #expect(model.openMenu?.alignment == alignment)
  }

  @Test func theCardMenuLinesUpLeftEdges() async {
    await open()
    model.openCardMenu(for: 1, at: .moreButton)
    #expect(model.openMenu?.alignment == .leading)
  }

  // MARK: the chip hover follows the chips (review round 1, finding 2)

  /// A category renamed or deleted under the pointer: its chip view goes
  /// and may send no exit. The hover must go with it, so a later right
  /// click off every card (in the search field) opens no stale menu.
  @Test func aGoneChipClearsTheChipHover() async {
    await open()
    model.hoverChip(.category(id: 8, name: "Replies"), inside: true)
    source.set(categories: [Base.brand, ClipCategory(id: 8, name: "Answers", position: 1)])
    model.refresh()
    await model.settle()
    #expect(model.hoveredChip == nil)
    #expect(!model.rightClick(at: Self.press))
    #expect(model.openMenu == nil)
  }

  @Test func aChipThatStaysKeepsTheHover() async {
    await open()
    let brand = ShelfChip.category(id: 7, name: "Brand")
    model.hoverChip(brand, inside: true)
    model.refresh()
    await model.settle()
    #expect(model.hoveredChip == brand)
  }
}
