import CoreGraphics
import Foundation
import Testing

@testable import ToteCore

/// Tote's own card menu (item R4a) in the shelf: how it opens (right click,
/// three dots, Ctrl+Return), that it shows the one `ShelfCardMenu`
/// definition, that Esc closes only the menu, and that every pick runs the
/// same `ShelfModel` call the old native menu ran.
@MainActor @Suite struct ShelfCardMenuModelTests {
  typealias Menu = ShelfCardMenuTests
  let source = FakeShelfSource(
    [
      ShelfModelTests.clip(1, "a note"),
      ShelfModelTests.clip(2, kind: .image),
      ShelfModelTests.clip(3, kind: .file),
    ],
    categories: [
      ClipCategory(id: 7, name: "Brand", position: 0, color: .teal),
      ClipCategory(id: 8, name: "Replies", position: 1, color: nil),
    ])
  let model: ShelfModel
  let recorder = ShelfModelTests.ActionRecorder()
  let scheduler = FakeScheduler()

  init() {
    model = ShelfModel(
      source: source, now: { ShelfModelTests.now }, calendar: ShelfModelTests.calendar)
    model.onAction = { [recorder] in recorder.actions.append($0) }
    model.menuScheduler = scheduler
  }

  private func open(with actions: [ShelfHostAction] = [Menu.sendToChat]) async {
    source.add(1, to: 7)
    model.hostActions = actions
    model.opened()
    await model.settle()
  }

  private var items: [ToteMenuItem<ShelfCardMenu.Command>] {
    model.cardMenu?.state.menu.items ?? []
  }

  /// The row of `title` in the open menu's top level.
  private func row(_ title: String) throws -> Int {
    try #require(items.firstIndex { $0.title == title })
  }

  // MARK: the one definition

  /// The menu draws `ShelfCardMenu.items` in order: one definition (S16),
  /// with Paste As and Categories as submenus, the ticks of Categories, and
  /// R6's Delete last in its own group, destructive (the fake source can
  /// delete).
  @Test func theMenuIsBuiltFromTheOneCardMenuDefinition() async throws {
    await open()
    let definition = try #require(model.menu(for: 1))
    let menu = definition.toteMenu
    #expect(
      menu.items.map(\.title) == [
        "Send to chat", "", "Paste As", "", "Pin", "Add to Favorites", "", "Categories", "",
        "Delete",
      ])
    #expect(
      menu.items.map(\.rowKind) == [
        .item, .separator, .submenu, .separator, .item, .item, .separator, .submenu, .separator,
        .item,
      ])
    #expect(menu.items[9].kind == .action(.item(.delete(title: "Delete"))))
    #expect(menu.items[9].role == .destructive)
    #expect(menu.items.dropLast().allSatisfy { $0.role == .normal })
    #expect(menu.items[0].kind == .action(.item(.host(Menu.sendToChat))))
    #expect(menu.items[4].kind == .action(.item(.pin(title: "Pin"))))
    let pasteAs = try #require(menu.items[2].submenu)
    #expect(pasteAs.items.map(\.title) == ["Plain Text", "Uppercase", "Lowercase", "Capitalized"])
    #expect(pasteAs.items[1].kind == .action(.paste(.uppercase)))
    let categories = try #require(menu.items[7].submenu)
    #expect(categories.items.map(\.title) == ["Brand", "Replies", "", "New Category…"])
    #expect(categories.items.map(\.isChecked) == [true, false, false, false])
    #expect(categories.items[1].kind == .action(.category(8)))
    #expect(categories.items[3].kind == .action(.newCategory))
    #expect(menu.items.allSatisfy { $0.isEnabled })
  }

  /// A shelf that cannot delete has no Delete row and no group for it.
  @Test func withoutDeletingThereIsNoDeleteRow() {
    let menu = ShelfCardMenu(
      pinTitle: "Pin", favouriteTitle: "Add to Favorites", categories: [], canDelete: false
    ).toteMenu
    #expect(menu.items.map(\.title) == ["Pin", "Add to Favorites", "", "Categories"])
  }

  /// With no category yet, Categories holds only "New Category…".
  @Test func withNoCategoryOnlyNewCategoryShows() {
    let menu = ShelfCardMenu(
      pinTitle: "Pin", favouriteTitle: "Add to Favorites", categories: []
    ).toteMenu
    #expect(menu.items.last?.submenu?.items.map(\.title) == ["New Category…"])
  }

  // MARK: opening

  @Test func aRightClickOnACardOpensItsMenuAtThePoint() async {
    await open()
    model.hover(2, inside: true)
    #expect(model.rightClick(at: CGPoint(x: 40, y: 50)))
    #expect(model.cardMenu?.clipID == 2)
    #expect(model.cardMenu?.anchor == .point(CGPoint(x: 40, y: 50)))
    #expect(model.cardMenu?.state.menu == model.menu(for: 2)?.toteMenu)
    // Opened by the pointer: nothing lit.
    #expect(model.cardMenu?.state.highlights == [nil])
  }

  @Test func aRightClickOffTheCardsOpensNothing() async {
    await open()
    #expect(!model.rightClick(at: .zero))
    #expect(model.cardMenu == nil)
  }

  @Test func theThreeDotsOpenTheMenuAtTheButton() async {
    await open()
    model.openCardMenu(for: 3, at: .moreButton)
    #expect(model.cardMenu?.clipID == 3)
    #expect(model.cardMenu?.anchor == .moreButton)
    #expect(model.cardMenu?.state.menu == model.menu(for: 3)?.toteMenu)
    // Opening sends, pastes and selects nothing.
    #expect(recorder.actions.isEmpty)
    #expect(model.selection == 1)
  }

  /// User decision (FINAL): Ctrl+Return opens the menu of the selected
  /// card, from the card row and from the search field, with its first
  /// item lit.
  @Test(arguments: [ShelfFocus.cards, .search])
  func controlReturnOpensTheSelectedCardsMenu(focus: ShelfFocus) async {
    await open()
    model.focus = focus
    #expect(model.handleBeforeText(ShelfKeyPress(.enter, modifiers: .control)))
    #expect(model.cardMenu?.clipID == 1)
    #expect(model.cardMenu?.anchor == .moreButton)
    #expect(model.cardMenu?.state.highlights == [0])
    #expect(recorder.actions.isEmpty)
  }

  @Test func otherKeysPassWhileNoMenuIsOpen() async {
    await open()
    #expect(!model.handleBeforeText(ShelfKeyPress(.enter)))
    #expect(!model.handleBeforeText(ShelfKeyPress(.escape)))
    #expect(!model.handleBeforeText(ShelfKeyPress(.character("a"))))
    #expect(model.cardMenu == nil)
  }

  @Test func noMenuOpensBehindTheEditorOrTheNotice() async {
    await open()
    model.newCategory()
    #expect(!model.handleBeforeText(ShelfKeyPress(.enter, modifiers: .control)))
    model.openCardMenu(for: 1, at: .moreButton)
    #expect(model.cardMenu == nil)
    model.cancelEditor()
    model.offerFirstRunNotice(ledger: ShelfNoticeTests.FakeLedger(), hostName: nil)
    model.opened()
    await model.settle()
    #expect(!model.handleBeforeText(ShelfKeyPress(.enter, modifiers: .control)))
    #expect(model.cardMenu == nil)
  }

  @Test func aMenuForAMissingCardDoesNotOpen() async {
    await open()
    model.openCardMenu(for: 99, at: .moreButton)
    #expect(model.cardMenu == nil)
  }

  // MARK: keys while open

  /// Esc closes the menu and is used up: the shelf stays open (`NotchModel`
  /// sends Esc to the shelf first, then closes the notch only if the shelf
  /// did not use it).
  @Test func escClosesOnlyTheMenu() async throws {
    await open()
    let notch = NotchModel(scheduler: scheduler)
    notch.update(screens: [ScreenFixtures.macBookPro14], settings: NotchScreenSettings())
    notch.openFromShortcut(pointerAt: CGPoint(x: 500, y: 800))
    model.openCardMenu(for: 1, at: .moreButton)
    notch.escape(after: model)
    #expect(model.cardMenu == nil)
    #expect(notch.openScreen != nil)
    // The panel's early look at the key also stops there.
    model.openCardMenu(for: 1, at: .moreButton)
    #expect(model.handleBeforeText(ShelfKeyPress(.escape)))
    #expect(model.cardMenu == nil)
    // With no menu, Esc goes on and closes the notch as before.
    notch.escape(after: model)
    #expect(notch.openScreen == nil)
  }

  @Test func escInASubmenuClosesOnlyTheSubmenu() async throws {
    await open()
    model.openCardMenu(for: 1, at: .moreButton)
    for _ in 0..<2 { model.handleBeforeText(ShelfKeyPress(.down)) }
    model.handleBeforeText(ShelfKeyPress(.right))
    #expect(model.cardMenu?.state.highlights == [2, 0])
    model.handleBeforeText(ShelfKeyPress(.escape))
    #expect(model.cardMenu?.state.highlights == [2])
  }

  /// While the menu is open it takes every key: a letter does not type into
  /// the search, an arrow does not move the card selection.
  @Test func theOpenMenuTakesEveryKey() async {
    await open()
    model.openCardMenu(for: 1, at: .moreButton)
    #expect(model.handleBeforeText(ShelfKeyPress(.character("x"))))
    #expect(model.handleBeforeText(ShelfKeyPress(.right)))
    #expect(model.handleBeforeText(ShelfKeyPress(.tab)))
    #expect(model.searchText.isEmpty)
    #expect(model.focus == .cards)
    #expect(model.selection == 1)
  }

  // MARK: picks run the same code as before

  struct Pick: Sendable, CustomTestStringConvertible {
    let name: String
    let path: [String]
    var testDescription: String { name }
  }

  /// Picks through the keyboard: type the first letters, Right into a
  /// submenu, Enter. Each must reach the same call the native menu used.
  private func pick(_ path: [String], on clip: Clip.ID) async throws {
    model.openCardMenu(for: clip, at: .moreButton)
    var items = self.items
    for (depth, title) in path.enumerated() {
      let index = try #require(items.firstIndex { $0.title == title })
      let level = (model.cardMenu?.state.highlights.count ?? 1) - 1
      // Move to the row with the arrows from the first item.
      while model.cardMenu?.state.highlights[level] != index {
        model.handleBeforeText(ShelfKeyPress(.down))
      }
      if depth < path.count - 1 {
        model.handleBeforeText(ShelfKeyPress(.right))
        items = items[index].submenu?.items ?? []
      } else {
        model.handleBeforeText(ShelfKeyPress(.enter))
      }
    }
    await model.settle()
  }

  @Test func aHostActionGoesThroughPickAndItsGuard() async throws {
    await open(with: [Menu.sendToChat])
    try await pick(["Send to chat"], on: 2)
    #expect(recorder.actions == [.host(actionID: "send-to-chat", clipID: 2)])
    #expect(model.selection == 2)
    #expect(model.cardMenu == nil)
  }

  /// The same guard as before: a menu opened before the host took the
  /// action away sends nothing.
  @Test func aStaleHostActionSendsNothing() async throws {
    await open(with: [Menu.sendToChat])
    model.openCardMenu(for: 1, at: .moreButton)
    model.hostActions = []
    model.handleBeforeText(ShelfKeyPress(.down))
    #expect(model.cardMenu?.state.highlights == [0])
    model.handleBeforeText(ShelfKeyPress(.enter))
    #expect(recorder.actions.isEmpty)
    #expect(model.cardMenu == nil)
  }

  @Test func pasteAsPastesThatVariant() async throws {
    await open()
    try await pick(["Paste As", "Uppercase"], on: 1)
    #expect(recorder.actions == [.paste(1, as: .uppercase)])
    #expect(model.selection == 1)
    #expect(model.cardMenu == nil)
  }

  @Test func pinAndFavouriteWrite() async throws {
    await open()
    try await pick(["Pin"], on: 1)
    try await pick(["Add to Favorites"], on: 1)
    #expect(model.menu(for: 1)?.pinTitle == "Unpin")
    #expect(model.menu(for: 1)?.favouriteTitle == "Remove from Favorites")
    #expect(recorder.actions.isEmpty)
  }

  @Test func aCategoryToggles() async throws {
    await open()
    try await pick(["Categories", "Replies"], on: 1)
    try await pick(["Categories", "Brand"], on: 1)
    #expect(source.members(of: 8) == [1])
    #expect(source.members(of: 7) == [])
  }

  @Test func newCategoryOpensTheEditorForThisCard() async throws {
    await open()
    try await pick(["Categories", "New Category…"], on: 3)
    #expect(model.editor == CategoryEditor(mode: .create(adding: 3)))
  }

  /// Delete (R6) from Tote's menu runs R6's `choose` path: the card goes
  /// at once and the undo bar shows.
  @Test func deleteRemovesTheCardWithUndo() async throws {
    await open()
    try await pick(["Delete"], on: 3)
    #expect(!model.entries.contains { $0.id == 3 })
    #expect(model.undo != nil)
    #expect(model.cardMenu == nil)
  }

  /// Every command runs exactly the call the native menu ran: compare each
  /// against a second model that gets the direct call.
  @Test func everyCommandRunsTheOldCall() async throws {
    await open(with: [Menu.sendToChat])
    let direct = ShelfModel(
      source: FakeShelfSource([ShelfModelTests.clip(1, "a note")]), now: { ShelfModelTests.now },
      calendar: ShelfModelTests.calendar)
    let directRecorder = ShelfModelTests.ActionRecorder()
    direct.onAction = { [directRecorder] in directRecorder.actions.append($0) }
    direct.hostActions = [Menu.sendToChat]
    direct.opened()
    await direct.settle()

    direct.choose(.host(Menu.sendToChat), on: 1)
    model.perform(.item(.host(Menu.sendToChat)), on: 1)
    direct.paste(1, as: .lowercase)
    model.perform(.paste(.lowercase), on: 1)
    #expect(recorder.actions == directRecorder.actions)
    direct.newCategory(adding: 1)
    model.perform(.newCategory, on: 1)
    #expect(model.editor == direct.editor)
  }

  // MARK: pointer

  @Test func aPressOutsideTheMenuClosesIt() async {
    await open()
    model.openCardMenu(for: 1, at: .point(CGPoint(x: 100, y: 800)))
    let frame = CGRect(x: 100, y: 500, width: 200, height: 300)
    model.setCardMenuFrames([frame])
    model.menuPointerDown(at: CGPoint(x: 150, y: 600))
    #expect(model.cardMenu != nil)
    model.menuPointerDown(at: CGPoint(x: 900, y: 600))
    #expect(model.cardMenu == nil)
  }

  /// Review round 1 (must-fix), kept by item R7: a Control-click opens
  /// the menu with its corner at the pointer, and its own mouse-up comes
  /// after. A quick click whose pointer wobbles a few points meanwhile
  /// must not pick (it would send the clip to the host by mistake). The
  /// next real click does pick.
  @Test func theControlClicksOwnReleasePicksNothing() async throws {
    await open()
    model.hover(1, inside: true)
    let corner = CGPoint(x: 100, y: 800)
    // The monitor sees the press before the panel opens the menu.
    model.menuPointerDown(at: corner)
    #expect(model.rightClick(at: corner))
    let kinds = items.map(\.rowKind)
    let height = ToteMenuMetrics.height(of: kinds)
    let frame = CGRect(x: 100, y: 800 - height, width: 200, height: height)
    model.setCardMenuFrames([frame])
    let wobble = CGPoint(x: 103, y: 796)
    model.menuPointerMoved(to: wobble)
    model.menuPointerUp(at: wobble)
    #expect(recorder.actions.isEmpty)
    #expect(model.cardMenu != nil)
    let first = ToteMenuLayout.rowFrames(kinds, in: frame)[0]
    let onFirst = CGPoint(x: first.minX + 8, y: first.midY)
    model.menuPointerDown(at: onFirst)
    model.menuPointerUp(at: onFirst)
    #expect(recorder.actions == [.host(actionID: "send-to-chat", clipID: 1)])
  }

  // MARK: hold, drag, release (item R7)

  /// The menu's top level placed so its first row ("Send to chat") is
  /// centred on `point`, as when the screen edge pushes the menu under the
  /// pointer.
  private func placeFirstRow(at point: CGPoint) {
    let kinds = items.map(\.rowKind)
    let height = ToteMenuMetrics.height(of: kinds)
    let top = point.y + ToteMenuMetrics.rowHeight / 2 + ToteMenuMetrics.padding
    model.setCardMenuFrames([CGRect(x: point.x - 100, y: top - height, width: 200, height: height)])
  }

  /// A right click held for the hold time: its release picks the row under
  /// it, with no move at all. The hold timer runs on the shelf's clock.
  @Test func aHeldRightClickPicksTheRowUnderIt() async throws {
    await open()
    model.hover(1, inside: true)
    let point = CGPoint(x: 300, y: 700)
    model.menuPointerDown(at: point)
    #expect(model.rightClick(at: point))
    placeFirstRow(at: point)
    scheduler.advance(by: ToteMenuTiming.holdToPick)
    model.menuPointerUp(at: point)
    #expect(recorder.actions == [.host(actionID: "send-to-chat", clipID: 1)])
    #expect(model.cardMenu == nil)
  }

  /// Released just before the hold time: a quick click, which only opens
  /// the menu.
  @Test func aRightClickReleasedBeforeTheHoldTimeOnlyOpens() async throws {
    await open()
    model.hover(1, inside: true)
    let point = CGPoint(x: 300, y: 700)
    model.menuPointerDown(at: point)
    #expect(model.rightClick(at: point))
    placeFirstRow(at: point)
    scheduler.advance(by: ToteMenuTiming.holdToPick - .milliseconds(1))
    model.menuPointerUp(at: point)
    #expect(recorder.actions.isEmpty)
    #expect(model.cardMenu != nil)
    #expect(scheduler.pendingCount == 0)
  }

  /// Right click, drag down onto the first row, release: it picks.
  @Test func aRightClickDraggedOntoARowPicksIt() async throws {
    await open()
    model.hover(1, inside: true)
    let corner = CGPoint(x: 100, y: 800)
    model.menuPointerDown(at: corner)
    #expect(model.rightClick(at: corner))
    let kinds = items.map(\.rowKind)
    let height = ToteMenuMetrics.height(of: kinds)
    let frame = CGRect(x: 100, y: 800 - height, width: 200, height: height)
    model.setCardMenuFrames([frame])
    let first = ToteMenuLayout.rowFrames(kinds, in: frame)[0]
    let onFirst = CGPoint(x: first.minX + 8, y: first.midY)
    model.menuPointerMoved(to: onFirst)
    model.menuPointerUp(at: onFirst)
    #expect(recorder.actions == [.host(actionID: "send-to-chat", clipID: 1)])
  }

  /// The three dots open the menu on the press, so it can be held and
  /// dragged onto a row; a quick click leaves the menu open.
  @Test func theThreeDotsOpenOnThePress() async throws {
    await open()
    model.hover(1, inside: true)
    let dots = CGPoint(x: 280, y: 820)
    #expect(model.pressMoreButton(on: 1, at: dots))
    #expect(model.cardMenu?.anchor == .moreButton)
    #expect(model.cardMenu?.clipID == 1)
    let kinds = items.map(\.rowKind)
    let height = ToteMenuMetrics.height(of: kinds)
    let frame = CGRect(x: 270, y: 806 - height, width: 200, height: height)
    model.setCardMenuFrames([frame])
    // A quick click: open, nothing picked.
    model.menuPointerUp(at: dots)
    #expect(model.cardMenu != nil)
    #expect(recorder.actions.isEmpty)
    // A second press on the dots closes their menu, as a macOS pull-down
    // button does (R4b review 1; it opened again before).
    model.menuPointerDown(at: dots)
    #expect(model.pressMoreButton(on: 1, at: dots))
    #expect(model.cardMenu == nil)
    model.menuPointerUp(at: dots)
    // Again, held and dragged onto Send to chat.
    model.menuPointerDown(at: dots)
    #expect(model.pressMoreButton(on: 1, at: dots))
    model.setCardMenuFrames([frame])
    let first = ToteMenuLayout.rowFrames(kinds, in: frame)[0]
    model.menuPointerMoved(to: CGPoint(x: first.midX, y: first.midY))
    model.menuPointerUp(at: CGPoint(x: first.midX, y: first.midY))
    #expect(recorder.actions == [.host(actionID: "send-to-chat", clipID: 1)])
  }

  /// A press on dots that do not show (a stale view) opens nothing: the
  /// dots show only on the hovered or selected card (R3).
  @Test func aPressOnHiddenDotsOpensNothing() async {
    await open()
    #expect(model.selection == 1)
    #expect(!model.pressMoreButton(on: 3, at: .zero))
    #expect(model.cardMenu == nil)
    #expect(model.pressMoreButton(on: 1, at: .zero))
  }

  /// The hold timer stops with the menu: it must not act on a menu that
  /// is gone.
  @Test func closingStopsTheHoldTimer() async {
    await open()
    model.hover(1, inside: true)
    #expect(model.rightClick(at: .zero))
    #expect(scheduler.pendingCount == 1)
    model.closeCardMenu()
    #expect(scheduler.pendingCount == 0)
  }

  /// The keyboard and VoiceOver open the menu with no press: no hold timer.
  @Test func openingWithoutAPressStartsNoHoldTimer() async {
    await open()
    model.openCardMenu(for: 1, at: .moreButton, fromKeyboard: true)
    #expect(scheduler.pendingCount == 0)
  }

  /// A click on a row picks it; the hover timer runs on the shelf's clock.
  @Test func pointerHoverAndClickPick() async throws {
    await open()
    model.openCardMenu(for: 1, at: .point(CGPoint(x: 100, y: 800)))
    let kinds = items.map(\.rowKind)
    let frame = CGRect(
      x: 100, y: 800 - ToteMenuMetrics.height(of: kinds), width: 200,
      height: ToteMenuMetrics.height(of: kinds))
    model.setCardMenuFrames([frame])
    let rows = ToteMenuLayout.rowFrames(kinds, in: frame)
    let pasteAs = try row("Paste As")
    model.menuPointerMoved(to: CGPoint(x: rows[pasteAs].midX, y: rows[pasteAs].midY))
    #expect(model.cardMenu?.state.highlights == [pasteAs])
    scheduler.advance(by: ToteMenuTiming.submenuDelay)
    #expect(model.cardMenu?.state.highlights == [pasteAs, nil])
    let pin = try row("Pin")
    model.menuPointerMoved(to: CGPoint(x: rows[pin].minX + 10, y: rows[pin].midY))
    model.menuPointerDown(at: CGPoint(x: rows[pin].minX + 10, y: rows[pin].midY))
    model.menuPointerUp(at: CGPoint(x: rows[pin].minX + 10, y: rows[pin].midY))
    await model.settle()
    #expect(model.cardMenu == nil)
    #expect(model.menu(for: 1)?.pinTitle == "Unpin")
  }

  // MARK: closing with the shelf

  @Test func closingTheShelfClosesTheMenu() async {
    await open()
    model.openCardMenu(for: 1, at: .moreButton)
    model.closed()
    #expect(model.cardMenu == nil)
    model.openCardMenu(for: 1, at: .moreButton)
    model.opened()
    #expect(model.cardMenu == nil)
  }

  @Test func theMenuClosesWhenItsCardGoes() async {
    await open()
    model.openCardMenu(for: 3, at: .moreButton)
    source.set(clips: [ShelfModelTests.clip(1, "a note")])
    model.refresh()
    await model.settle()
    #expect(model.cardMenu == nil)
  }

  /// A pending hover timer stops with the menu: it must not act on a
  /// menu that is gone.
  @Test func closingStopsThePendingHover() async {
    await open()
    model.openCardMenu(for: 1, at: .point(.zero))
    let kinds = items.map(\.rowKind)
    let frame = CGRect(x: 0, y: 0, width: 200, height: ToteMenuMetrics.height(of: kinds))
    model.setCardMenuFrames([frame])
    let rows = ToteMenuLayout.rowFrames(kinds, in: frame)
    model.menuPointerMoved(to: CGPoint(x: rows[2].midX, y: rows[2].midY))
    #expect(scheduler.pendingCount == 1)
    model.closeCardMenu()
    #expect(scheduler.pendingCount == 0)
  }
}
