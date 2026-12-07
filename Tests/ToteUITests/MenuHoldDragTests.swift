import AppKit
import Testing

@testable import ToteCore
@testable import ToteUI

/// Hold, drag, release in Tote's menu (item R7), through the AppKit layer:
/// the panel opens the menu on the press (right click, Control-click, the
/// three dots) and keeps that press's drag and release from the views
/// under it; the controller feeds every press, drag and release (both
/// buttons) to the menu. Events are made in the test and handed in; no
/// real mouse, window on screen or event monitor is used.
@MainActor @Suite struct MenuHoldDragTests {
  /// A clock that never fires: the hold timer is ToteCore's, tested there.
  final class StillScheduler: NotchScheduler {
    final class Handle: NotchCancellable { func cancel() {} }
    func schedule(after delay: Duration, _ fire: @escaping @MainActor () -> Void)
      -> any NotchCancellable
    { Handle() }
  }

  /// Records which mouse events the panel passes on to the views.
  final class Passed { var events: [NSEvent.EventType] = [] }

  final class Recorder { var actions: [ShelfAction] = [] }

  let recorder = Recorder()
  let shelf: ShelfModel

  init() {
    shelf = ShelfModel(
      source: StaticShelfSource(ShelfFixtures.items), now: { ShelfFixtures.now },
      calendar: ShelfFixtures.calendar)
    shelf.onAction = { [recorder] in recorder.actions.append($0) }
    shelf.menuScheduler = StillScheduler()
  }

  func openShelf() async {
    shelf.hostActions = [HostButtonSnapshotTests.chat, HostButtonSnapshotTests.quickNote]
    shelf.opened()
    await shelf.settle()
  }

  static func mouse(_ type: NSEvent.EventType, at point: CGPoint, flags: NSEvent.ModifierFlags = [])
    -> NSEvent
  {
    NotchPanelMenuEventTests.mouse(type, at: point, flags: flags)
  }

  /// The open menu's top level with its corner at `corner` (as a right
  /// click places it), and the centre of its first row ("Send to chat").
  func placeMenu(at corner: CGPoint) -> CGPoint {
    let kinds = shelf.cardMenu?.state.menu.items.map(\.rowKind) ?? []
    let height = ToteMenuMetrics.height(of: kinds)
    let frame = CGRect(x: corner.x, y: corner.y - height, width: 200, height: height)
    shelf.setCardMenuFrames([frame])
    let first = ToteMenuLayout.rowFrames(kinds, in: frame)[0]
    return CGPoint(x: first.midX, y: first.midY)
  }

  func controller() -> NotchWindowController {
    NotchWindowController(
      model: NotchModel(scheduler: StillScheduler()), settings: NotchScreenSettings(),
      shelf: shelf, resources: ShelfFixtures.resources, menuWindows: ToteMenuWindows())
  }

  // MARK: the panel

  /// A panel whose content holds card 2's three dots at (100, 50).
  func panelWithDots() -> (NotchPanel, NSView) {
    let panel = NotchPanel(frame: CGRect(x: 300, y: 600, width: 400, height: 300))
    let content = NSView(frame: CGRect(x: 0, y: 0, width: 400, height: 300))
    let dots = MenuAnchorView(frame: CGRect(x: 100, y: 50, width: 28, height: 28))
    dots.clipID = 2
    content.addSubview(dots)
    panel.contentView = content
    return (panel, content)
  }

  /// A plain press on the three dots goes to the menu on the button-down,
  /// with the card and the screen point; a press elsewhere does not.
  @Test func aPressOnTheThreeDotsOpensOnTheDown() {
    let (panel, _) = panelWithDots()
    var presses: [(Clip.ID, CGPoint)] = []
    panel.onMoreButtonPress = { id, point in
      presses.append((id, point))
      return true
    }
    panel.sendEvent(Self.mouse(.leftMouseDown, at: CGPoint(x: 110, y: 60)))
    panel.sendEvent(Self.mouse(.leftMouseUp, at: CGPoint(x: 110, y: 60)))
    panel.sendEvent(Self.mouse(.leftMouseDown, at: CGPoint(x: 10, y: 10)))
    #expect(presses.count == 1)
    #expect(presses.first?.0 == 2)
    #expect(presses.first?.1 == CGPoint(x: 410, y: 660))
  }

  /// The dots are found by where they are in the window, only while they
  /// show, and only the part not clipped away (a card scrolled under the
  /// edge of the row).
  @Test func theThreeDotsAreFoundUnderThePointerOnly() throws {
    let (panel, content) = panelWithDots()
    #expect(MenuAnchorView.at(CGPoint(x: 127, y: 77), in: content)?.clipID == 2)
    #expect(MenuAnchorView.at(CGPoint(x: 129, y: 60), in: content) == nil)
    let dots = try #require(content.subviews.first)
    dots.isHidden = true
    #expect(MenuAnchorView.at(CGPoint(x: 110, y: 60), in: content) == nil)
    dots.isHidden = false
    // A clip view that shows only the left half of the dots.
    let clip = NSView(frame: CGRect(x: 100, y: 50, width: 14, height: 28))
    dots.removeFromSuperview()
    dots.frame.origin = .zero
    clip.addSubview(dots)
    content.addSubview(clip)
    #expect(MenuAnchorView.at(CGPoint(x: 105, y: 60), in: content)?.clipID == 2)
    #expect(MenuAnchorView.at(CGPoint(x: 120, y: 60), in: content) == nil)
    _ = panel
  }

  /// The press that opened the menu (three dots, right click, Control-
  /// click) never reaches the views: no card tap (paste), no card drag-out
  /// (S13), no SwiftUI button. Its drag and release are kept from them
  /// too. The next plain press goes through as before.
  @Test func theMenuPressAndItsDragAndReleaseStayOffTheViews() {
    let (panel, _) = panelWithDots()
    let passed = Passed()
    panel.onPassOn = { passed.events.append($0.type) }
    panel.onMoreButtonPress = { _, _ in true }
    panel.onRightClick = { _ in true }
    let dots = CGPoint(x: 110, y: 60)
    panel.sendEvent(Self.mouse(.leftMouseDown, at: dots))
    panel.sendEvent(Self.mouse(.leftMouseDragged, at: CGPoint(x: 110, y: 20)))
    panel.sendEvent(Self.mouse(.leftMouseUp, at: CGPoint(x: 110, y: 20)))
    panel.sendEvent(Self.mouse(.rightMouseDown, at: CGPoint(x: 200, y: 200)))
    panel.sendEvent(Self.mouse(.rightMouseDragged, at: CGPoint(x: 220, y: 180)))
    panel.sendEvent(Self.mouse(.rightMouseUp, at: CGPoint(x: 220, y: 180)))
    panel.sendEvent(Self.mouse(.leftMouseDown, at: CGPoint(x: 200, y: 200), flags: .control))
    panel.sendEvent(Self.mouse(.leftMouseDragged, at: CGPoint(x: 220, y: 180)))
    panel.sendEvent(Self.mouse(.leftMouseUp, at: CGPoint(x: 220, y: 180)))
    #expect(passed.events.isEmpty)
    // A plain click off the dots: the view gets it all.
    panel.sendEvent(Self.mouse(.leftMouseDown, at: CGPoint(x: 10, y: 10)))
    panel.sendEvent(Self.mouse(.leftMouseUp, at: CGPoint(x: 10, y: 10)))
    #expect(passed.events == [.leftMouseDown, .leftMouseUp])
  }

  /// When the menu does not open (no card there, the editor covers the
  /// cards), the press goes on to the views as before.
  @Test func aPressTheMenuDoesNotTakeGoesOn() {
    let (panel, _) = panelWithDots()
    let passed = Passed()
    panel.onPassOn = { passed.events.append($0.type) }
    panel.onMoreButtonPress = { _, _ in false }
    panel.sendEvent(Self.mouse(.leftMouseDown, at: CGPoint(x: 110, y: 60)))
    panel.sendEvent(Self.mouse(.leftMouseUp, at: CGPoint(x: 110, y: 60)))
    #expect(passed.events == [.leftMouseDown, .leftMouseUp])
  }

  /// The controller connects the panel's right click and three-dot press
  /// to the shelf (R4a X2, now testable): each opens the card menu on the
  /// press.
  @Test func theControllerConnectsThePanelToTheShelf() async {
    await openShelf()
    let (panel, _) = panelWithDots()
    NotchWindowController.connectCardMenu(of: panel, to: shelf)
    shelf.hover(2, inside: true)
    panel.sendEvent(Self.mouse(.leftMouseDown, at: CGPoint(x: 110, y: 60)))
    #expect(shelf.cardMenu?.clipID == 2)
    #expect(shelf.cardMenu?.anchor == .moreButton)
    panel.sendEvent(Self.mouse(.leftMouseUp, at: CGPoint(x: 110, y: 60)))
    shelf.closeCardMenu()
    panel.sendEvent(Self.mouse(.rightMouseDown, at: CGPoint(x: 10, y: 20)))
    #expect(shelf.cardMenu?.anchor == .point(CGPoint(x: 310, y: 620)))
  }

  // MARK: the controller's pointer path

  /// R4a review nice-to-have 6 (mutation Q3): the controller sends every
  /// button-down to the menu. A click on a row picks it; a press outside
  /// closes the menu.
  @Test func theControllerSendsPressesToTheMenu() async {
    await openShelf()
    let controller = controller()
    shelf.openCardMenu(for: 2, at: .point(CGPoint(x: 300, y: 700)))
    let row = placeMenu(at: CGPoint(x: 300, y: 700))
    controller.pointer(.leftMouseDown, at: row, inTote: true)
    controller.pointer(.leftMouseUp, at: row, inTote: true)
    #expect(recorder.actions == [.host(actionID: "send-to-chat", clipID: 2)])
    shelf.openCardMenu(for: 2, at: .point(CGPoint(x: 300, y: 700)))
    _ = placeMenu(at: CGPoint(x: 300, y: 700))
    controller.pointer(.leftMouseDown, at: CGPoint(x: 1000, y: 100), inTote: false)
    #expect(shelf.cardMenu == nil)
  }

  /// Right button held, dragged onto a row, released: the controller
  /// feeds the right drag and the right release, and the row is picked.
  @Test func aRightDragAndReleasePicks() async {
    await openShelf()
    let controller = controller()
    shelf.hover(2, inside: true)
    let corner = CGPoint(x: 300, y: 700)
    controller.pointer(.rightMouseDown, at: corner, inTote: true)
    #expect(shelf.rightClick(at: corner))
    let row = placeMenu(at: corner)
    controller.pointer(.rightMouseDragged, at: row, inTote: true)
    #expect(shelf.cardMenu?.state.highlights == [0])
    controller.pointer(.rightMouseUp, at: row, inTote: true)
    #expect(recorder.actions == [.host(actionID: "send-to-chat", clipID: 2)])
  }

  /// A quick right click: its release leaves the menu open, nothing picked.
  @Test func aQuickRightClickOnlyOpens() async {
    await openShelf()
    let controller = controller()
    shelf.hover(2, inside: true)
    let corner = CGPoint(x: 300, y: 700)
    controller.pointer(.rightMouseDown, at: corner, inTote: true)
    #expect(shelf.rightClick(at: corner))
    _ = placeMenu(at: corner)
    controller.pointer(.rightMouseUp, at: corner, inTote: true)
    #expect(shelf.cardMenu != nil)
    #expect(recorder.actions.isEmpty)
  }

  /// The monitors listen to both buttons' drags and releases, so a held
  /// right button reaches the menu.
  @Test func theMonitorsHearBothButtons() {
    let mask = NotchWindowController.monitoredEvents
    for type: NSEvent.EventType in [
      .mouseMoved, .leftMouseDown, .leftMouseDragged, .leftMouseUp, .rightMouseDown,
      .rightMouseDragged, .rightMouseUp, .otherMouseDown,
    ] {
      #expect(mask.contains(NSEvent.EventTypeMask(type: type)), "\(type)")
    }
  }
}
