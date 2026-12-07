import CoreGraphics
import Foundation
import Testing

@testable import ToteCore

/// The notch's other menus on Tote's own black menu (item R4b): the types
/// chip, a category chip's Edit…/Delete…, and the preview panel's "Send
/// to the app" (more actions) and "Move to category" menus. Each has one
/// definition here; each pick runs exactly the call the native menu ran;
/// keys and the pointer work as in the card menu (R4a); Esc closes only
/// the menu.
@MainActor @Suite struct ControlMenuModelTests {
  static let brand = ClipCategory(id: 7, name: "Brand", position: 0, color: .teal)
  static let replies = ClipCategory(id: 8, name: "Replies", position: 1, color: nil)

  nonisolated static func action(_ id: String) -> ShelfHostAction {
    ShelfHostAction(id: id, label: "Send to \(id)", kinds: nil)
  }

  /// Four actions: two buttons on the preview, two in its menu.
  nonisolated static let actions = ["a", "b", "c", "d"].map(action)

  let source = FakeShelfSource(
    [
      ShelfModelTests.clip(1, "a note"),
      ShelfModelTests.clip(2, kind: .image),
      ShelfModelTests.clip(3, kind: .file),
    ],
    categories: [brand, replies])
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

  private func open(with actions: [ShelfHostAction] = actions) async {
    model.hostActions = actions
    model.opened()
    await model.settle()
  }

  /// The shelf with clip 1 in the preview, its details loaded.
  private func preview() async {
    await open()
    model.togglePreview(of: 1)
    await model.settle()
  }

  private var items: [ToteMenuItem<ControlMenu.Command>] {
    model.controlMenu?.state.menu.items ?? []
  }

  /// Lays the open menu out at the top left of a big screen, as the view
  /// does, and returns its row frames.
  @discardableResult
  private func layOut() -> [CGRect] {
    let kinds = items.map(\.rowKind)
    let height = ToteMenuMetrics.height(of: kinds)
    let frame = CGRect(x: 100, y: 800 - height, width: 200, height: height)
    model.setOpenMenuFrames([frame])
    return ToteMenuLayout.rowFrames(kinds, in: frame)
  }

  private func click(_ row: CGRect) {
    let point = CGPoint(x: row.minX + 10, y: row.midY)
    model.menuPointerMoved(to: point)
    model.menuPointerDown(at: point)
    model.menuPointerUp(at: point)
  }

  // MARK: the definitions (one per menu)

  /// The types chip lists what its native menu listed: "All types", a
  /// separator, then every kind by its menu title. No ticks (the native
  /// menu had none).
  @Test func theTypesMenu() {
    let menu = ControlMenu.types
    #expect(
      menu.items.map(\.title) == ["All types", ""] + ClipKind.allCases.map(\.menuTitle))
    #expect(menu.items[0].kind == .action(.kind(nil)))
    #expect(menu.items[1].rowKind == .separator)
    #expect(
      menu.items.dropFirst(2).map(\.kind) == ClipKind.allCases.map { .action(.kind($0)) })
    #expect(menu.items.allSatisfy { !$0.isChecked && $0.isEnabled && $0.role == .normal })
  }

  @Test func aCategoryChipsMenu() {
    let menu = ControlMenu.category(7)
    #expect(menu.items.map(\.title) == ["Edit…", "Delete…"])
    #expect(menu.items.map(\.kind) == [.action(.editCategory(7)), .action(.deleteCategory(7))])
    #expect(menu.items.allSatisfy { $0.role == .normal && $0.isEnabled })
  }

  struct SplitCase: Sendable, CustomTestStringConvertible {
    let count: Int
    let buttons: [String]
    let menu: [String]
    var testDescription: String { "\(count) actions" }
  }

  /// The preview shows the first two actions as buttons; the rest go in
  /// the "Send to the app" menu, in the host's order.
  @Test(arguments: [
    SplitCase(count: 0, buttons: [], menu: []),
    SplitCase(count: 1, buttons: ["a"], menu: []),
    SplitCase(count: 2, buttons: ["a", "b"], menu: []),
    SplitCase(count: 3, buttons: ["a", "b"], menu: ["c"]),
    SplitCase(count: 4, buttons: ["a", "b"], menu: ["c", "d"]),
  ])
  func previewActionsSplit(_ test: SplitCase) {
    let actions = Array(Self.actions.prefix(test.count))
    #expect(PreviewHostActions.buttons(actions).map(\.id) == test.buttons)
    #expect(PreviewHostActions.more(actions).map(\.id) == test.menu)
  }

  @Test func thePreviewActionsMenu() {
    let menu = ControlMenu.previewActions(Array(Self.actions.suffix(2)), on: 4)
    #expect(menu.items.map(\.title) == ["Send to c", "Send to d"])
    #expect(menu.items.map(\.kind) == [.action(.host("c", clip: 4)), .action(.host("d", clip: 4))])
  }

  @Test func thePreviewCategoryMenuTicksTheClipsCategories() {
    let preview = ShelfPreview(
      card: ShelfCard(
        ShelfItem(clip: ShelfModelTests.clip(1, "a note")), now: ShelfModelTests.now, slot: nil),
      detail: ClipPreviewDetail(text: "a note", textLength: 6, categoryIDs: [8]), failed: false,
      categories: [Self.brand, Self.replies])
    let menu = ControlMenu.previewCategories(preview)
    #expect(menu.items.map(\.title) == ["Brand", "Replies"])
    #expect(menu.items.map(\.isChecked) == [false, true])
    #expect(
      menu.items.map(\.kind) == [
        .action(.previewCategory(7, clip: 1)), .action(.previewCategory(8, clip: 1)),
      ])
  }

  /// The folder button is off with no categories, so its menu never
  /// opens empty.
  @Test func noCategoriesNoPreviewCategoryMenu() async {
    source.set(categories: [])
    await preview()
    #expect(model.preview.state?.canMoveToCategory == false)
    model.openControlMenu(.previewCategories(1), at: .control)
    #expect(model.controlMenu == nil)
  }

  // MARK: opening

  @Test func theTypesChipOpensItsMenuUnderTheChip() async {
    await open()
    model.openControlMenu(.types, at: .control)
    #expect(model.controlMenu?.owner == .types)
    #expect(model.controlMenu?.anchor == .control)
    #expect(model.controlMenu?.state.menu == ControlMenu.types)
    // Opened by the pointer: nothing lit, as on macOS.
    #expect(model.controlMenu?.state.highlights == [nil])
    #expect(model.openMenu == .control(model.controlMenu!))
  }

  /// A right click (or Control-click) on a category chip opens its menu at
  /// the pointer, as its native context menu did.
  @Test func aRightClickOnACategoryChipOpensItsMenu() async {
    await open()
    model.hoverChip(.category(id: 7, name: "Brand"), inside: true)
    #expect(model.rightClick(at: CGPoint(x: 40, y: 900)))
    #expect(model.controlMenu?.owner == .category(7))
    #expect(model.controlMenu?.anchor == .point(CGPoint(x: 40, y: 900)))
    #expect(model.controlMenu?.state.menu == ControlMenu.category(7))
    #expect(model.cardMenu == nil)
  }

  /// No other chip had a right-click menu; the click goes on.
  @Test(arguments: [ShelfChip.types, .all, .favourites, .screenshots, .newCategory])
  func aRightClickOnAnotherChipOpensNothing(_ chip: ShelfChip) async {
    await open()
    model.hoverChip(chip, inside: true)
    #expect(!model.rightClick(at: .zero))
    #expect(model.openMenu == nil)
  }

  /// A late "left" for a chip the pointer already left does not clear the
  /// chip it is on now, as for cards.
  @Test func chipHoverFollowsThePointer() async {
    await open()
    let brand = ShelfChip.category(id: 7, name: "Brand")
    let replies = ShelfChip.category(id: 8, name: "Replies")
    model.hoverChip(brand, inside: true)
    model.hoverChip(replies, inside: true)
    model.hoverChip(brand, inside: false)
    #expect(model.hoveredChip == replies)
    model.hoverChip(replies, inside: false)
    #expect(model.hoveredChip == nil)
    #expect(!model.rightClick(at: .zero))
  }

  @Test func aCardStillWinsTheRightClick() async {
    await open()
    model.hoverChip(.category(id: 7, name: "Brand"), inside: true)
    model.hover(1, inside: true)
    #expect(model.rightClick(at: .zero))
    #expect(model.cardMenu?.clipID == 1)
    #expect(model.controlMenu == nil)
  }

  @Test func aGoneCategoryHasNoMenu() async {
    await open()
    model.openControlMenu(.category(99), at: .control)
    #expect(model.controlMenu == nil)
  }

  /// One menu at a time: each closes the other.
  @Test func onlyOneMenuIsOpen() async {
    await open()
    model.openCardMenu(for: 1, at: .moreButton)
    model.openControlMenu(.types, at: .control)
    #expect(model.cardMenu == nil)
    #expect(model.controlMenu != nil)
    model.openCardMenu(for: 1, at: .moreButton)
    #expect(model.controlMenu == nil)
    #expect(model.cardMenu != nil)
  }

  @Test func thePreviewMenusOpenForThePreviewedClip() async throws {
    await preview()
    model.openControlMenu(.previewActions(1), at: .control)
    #expect(
      model.controlMenu?.state.menu
        == ControlMenu.previewActions(
          Array(Self.actions.suffix(2)), on: 1))
    let state = try #require(model.preview.state)
    model.openControlMenu(.previewCategories(1), at: .control)
    #expect(model.controlMenu?.state.menu == ControlMenu.previewCategories(state))
    #expect(items.map(\.isChecked) == [true, false])
  }

  /// No menu for a clip the preview does not show, none with no actions
  /// past the buttons, and none before the clip's categories are known
  /// (the folder button is off then).
  @Test func thePreviewMenusOpenOnlyWhenTheirButtonWorks() async {
    await preview()
    model.openControlMenu(.previewActions(2), at: .control)
    #expect(model.controlMenu == nil)
    model.openControlMenu(.previewCategories(2), at: .control)
    #expect(model.controlMenu == nil)
    model.hostActions = Array(Self.actions.prefix(2))
    model.openControlMenu(.previewActions(1), at: .control)
    #expect(model.controlMenu == nil)

    previewSource.hold()
    model.togglePreview(of: 2)
    model.openControlMenu(.previewCategories(2), at: .control)
    #expect(model.controlMenu == nil)
    previewSource.releaseAll()
    await model.settle()
  }

  // MARK: picks run the old calls

  /// Each pick runs what the native menu's button ran, on a second model
  /// called directly.
  @Test func eachChipPickRunsTheOldCall() async throws {
    let direct = ShelfModel(
      source: FakeShelfSource([ShelfModelTests.clip(1, "a note")], categories: [Self.brand]),
      now: { ShelfModelTests.now }, calendar: ShelfModelTests.calendar)
    direct.opened()
    await direct.settle()
    await open()

    direct.pick(kind: .image)
    model.perform(.kind(.image))
    #expect(model.filter == direct.filter)
    #expect(model.filter == .kind(.image))
    direct.pick(kind: nil)
    model.perform(.kind(nil))
    #expect(model.filter == direct.filter)

    direct.editCategory(7)
    model.perform(.editCategory(7))
    #expect(model.editor == direct.editor)
    #expect(model.editor?.mode == .edit(7))
    direct.cancelEditor()
    model.cancelEditor()
    direct.deleteCategory(7)
    model.perform(.deleteCategory(7))
    #expect(model.editor == direct.editor)
    #expect(model.editor?.isConfirmingDelete == true)
  }

  /// "Send to the app" goes through `pick` and its guard (DESIGN.md
  /// decision 5), with the previewed clip.
  @Test func aPreviewActionGoesThroughPick() async throws {
    await preview()
    model.openControlMenu(.previewActions(1), at: .control)
    let rows = layOut()
    model.menuPointerDown(at: CGPoint(x: rows[1].minX + 10, y: rows[1].midY))
    model.menuPointerUp(at: CGPoint(x: rows[1].minX + 10, y: rows[1].midY))
    #expect(recorder.actions == [.host(actionID: "d", clipID: 1)])
    #expect(model.controlMenu == nil)
  }

  /// The host took the action away while the menu was open: nothing is
  /// sent (the guard in `pick`).
  @Test func aStalePreviewActionSendsNothing() async throws {
    await preview()
    model.openControlMenu(.previewActions(1), at: .control)
    model.hostActions = Array(Self.actions.prefix(3))
    model.handleBeforeText(ShelfKeyPress(.down))
    model.handleBeforeText(ShelfKeyPress(.down))
    #expect(model.controlMenu?.state.highlights == [1])
    model.handleBeforeText(ShelfKeyPress(.enter))
    #expect(recorder.actions.isEmpty)
    #expect(model.controlMenu == nil)
  }

  @Test func aPreviewCategoryPickMovesThePreviewedClip() async throws {
    await preview()
    model.openControlMenu(.previewCategories(1), at: .control)
    click(layOut()[1])
    await model.settle()
    #expect(previewSource.writes.map(\.category) == [8])
    #expect(previewSource.writes.map(\.member) == [true])
    #expect(previewSource.writes.map(\.clip) == [1])
    #expect(model.controlMenu == nil)
  }

  /// A pick for a clip the preview no longer shows writes nothing.
  @Test func aPreviewCategoryPickForAnotherClipDoesNothing() async {
    await preview()
    model.perform(.previewCategory(8, clip: 2))
    await model.settle()
    #expect(previewSource.writes.isEmpty)
  }

  // MARK: keys

  /// Arrows and Enter as in R4a; the open menu takes every key, so a
  /// letter jumps in the menu and never reaches the search.
  @Test func keysDriveTheTypesMenu() async {
    await open()
    model.openControlMenu(.types, at: .control)
    #expect(model.handleBeforeText(ShelfKeyPress(.character("l"))))
    #expect(model.controlMenu?.state.highlights == [3])
    #expect(model.searchText.isEmpty)
    model.handleBeforeText(ShelfKeyPress(.down))
    model.handleBeforeText(ShelfKeyPress(.enter))
    #expect(model.filter == .kind(ClipKind.allCases[2]))
    #expect(model.controlMenu == nil)
  }

  /// From VoiceOver or the keyboard, the first row is lit.
  @Test func openedFromTheKeyboardLightsTheFirstRow() async {
    await open()
    model.openControlMenu(.category(7), at: .control, fromKeyboard: true)
    #expect(model.controlMenu?.state.highlights == [0])
    model.handleBeforeText(ShelfKeyPress(.enter))
    #expect(model.editor?.mode == .edit(7))
  }

  /// Esc closes only the menu: the key is taken before the panel's Esc
  /// (which would close the shelf), and the editor is not touched.
  @Test func escClosesOnlyTheMenu() async {
    await open()
    model.editCategory(8)
    model.hoverChip(.category(id: 7, name: "Brand"), inside: true)
    model.rightClick(at: .zero)
    #expect(model.handleBeforeText(ShelfKeyPress(.escape)))
    #expect(model.controlMenu == nil)
    #expect(model.editor?.mode == .edit(8))
    // The cancel path (`cancelOperation`) closes the menu first too.
    model.openControlMenu(.types, at: .control)
    #expect(model.escape())
    #expect(model.controlMenu == nil)
    #expect(model.editor?.mode == .edit(8))
  }

  /// With no menu open, keys go on as before.
  @Test func withNoMenuKeysGoOn() async {
    await open()
    #expect(!model.handleBeforeText(ShelfKeyPress(.down)))
  }

  /// VoiceOver presses a row.
  @Test func voiceOverPressesARow() async {
    await open()
    model.openControlMenu(.category(7), at: .control)
    model.activateMenuRow(level: 0, row: 1)
    #expect(model.editor?.isConfirmingDelete == true)
  }

  // MARK: pointer

  @Test func aPressOutsideTheMenuClosesIt() async {
    await open()
    model.openControlMenu(.types, at: .control)
    let rows = layOut()
    model.menuPointerDown(at: CGPoint(x: rows[0].midX, y: rows[0].midY))
    #expect(model.controlMenu != nil)
    model.menuPointerDown(at: CGPoint(x: 900, y: 100))
    #expect(model.controlMenu == nil)
    #expect(model.filter == .all)
  }

  /// The quick click that opened the menu ends with a release; with a
  /// small wobble it picks nothing (R4a review round 1, kept by R7's
  /// rule; a hold or a drag onto a row picks, `ControlMenuPressTests`).
  /// The next click picks.
  @Test func theOpeningClicksReleasePicksNothing() async {
    await open()
    model.hoverChip(.category(id: 7, name: "Brand"), inside: true)
    model.menuPointerDown(at: CGPoint(x: 100, y: 800))
    #expect(model.rightClick(at: CGPoint(x: 100, y: 800)))
    let rows = layOut()
    let wobble = CGPoint(x: 103, y: 797)
    model.menuPointerMoved(to: wobble)
    model.menuPointerUp(at: wobble)
    let onFirst = CGPoint(x: rows[0].minX + 8, y: rows[0].midY)
    #expect(model.editor == nil)
    #expect(model.controlMenu != nil)
    model.menuPointerDown(at: onFirst)
    model.menuPointerUp(at: onFirst)
    #expect(model.editor?.mode == .edit(7))
  }

  @Test func hoverLightsARow() async {
    await open()
    model.openControlMenu(.types, at: .control)
    let rows = layOut()
    model.menuPointerMoved(to: CGPoint(x: rows[4].midX, y: rows[4].midY))
    #expect(model.controlMenu?.state.highlights == [4])
    #expect(model.controlMenu?.state.frames.count == 1)
  }

  // MARK: closing

  @Test func closingOrOpeningTheShelfClosesTheMenu() async {
    await open()
    model.openControlMenu(.types, at: .control)
    model.closed()
    #expect(model.controlMenu == nil)
    model.openControlMenu(.types, at: .control)
    model.opened()
    #expect(model.controlMenu == nil)
    #expect(model.hoveredChip == nil)
  }

  @Test func aCategoryMenuClosesWhenItsCategoryGoes() async {
    await open()
    model.openControlMenu(.category(8), at: .control)
    source.set(categories: [Self.brand])
    model.refresh()
    await model.settle()
    #expect(model.controlMenu == nil)
  }

  /// The preview moved to another clip or closed: its menus go with it.
  @Test func aPreviewMenuClosesWhenThePreviewMoves() async {
    await preview()
    model.openControlMenu(.previewActions(1), at: .control)
    model.togglePreview(of: 2)
    #expect(model.controlMenu == nil)
    await model.settle()
    model.openControlMenu(.previewCategories(2), at: .control)
    #expect(model.controlMenu != nil)
    model.togglePreview(of: 2)
    #expect(model.controlMenu == nil)
  }

  /// The chip menus do not follow the preview.
  @Test func aChipMenuStaysWhenThePreviewMoves() async {
    await preview()
    model.openControlMenu(.types, at: .control)
    model.togglePreview(of: 2)
    #expect(model.controlMenu != nil)
  }

  @Test func closingStopsThePendingHover() async {
    await open()
    model.openControlMenu(.types, at: .control)
    layOut()
    model.closeControlMenu()
    #expect(scheduler.pendingCount == 0)
    #expect(model.openMenu == nil)
  }
}
