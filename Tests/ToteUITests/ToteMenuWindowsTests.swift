import AppKit
import SwiftUI
import Testing

@testable import ToteCore
@testable import ToteUI

/// The card menu's panels (item R4a), with a presenter that shows nothing:
/// no window reaches the screen and no real key focus moves.
@MainActor @Suite struct ToteMenuWindowsTests {
  final class Shown {
    var visible: Set<ObjectIdentifier> = []
    var key: Set<ObjectIdentifier> = []
    /// Fades started and not yet ended: each ends when the test runs it.
    var fades: [@MainActor () -> Void] = []
  }

  let shown = Shown()

  func windows() -> ToteMenuWindows {
    ToteMenuWindows(
      presenter: .init(
        show: { [shown] in shown.visible.insert(ObjectIdentifier($0)) },
        hide: { [shown] in shown.visible.remove(ObjectIdentifier($0)) },
        fadeOut: { [shown] _, done in shown.fades.append(done) }),
      isKey: { [shown] in shown.key.contains(ObjectIdentifier($0)) })
  }

  static let screen = CGRect(x: 0, y: 0, width: 1512, height: 982)

  /// The ToteCore test menu: items, separators, a disabled row, Paste As,
  /// Categories (Brand ticked), Delete.
  static let menu = ToteMenu<String>([
    .action("Send to chat", "send"),
    .separator,
    .submenu("Paste As", [.action("Plain Text", "plain"), .action("Uppercase", "upper")]),
    .separator,
    .action("Pin", "pin"),
    .action("Disabled", "off", isEnabled: false),
    .action("Favorite", "fav"),
    .separator,
    .submenu(
      "Categories",
      [
        .action("Brand", "c1", isChecked: true), .action("Replies", "c2"), .separator,
        .action("New Category…", "new"),
      ]),
    .separator,
    .action("Delete", "delete", role: .destructive),
  ])

  func levels(_ highlights: [Int?]) -> [ToteMenuLevel] {
    ToteMenuState(menu: Self.menu, highlights: highlights).levels
  }

  @Test func onePanelPerOpenLevelWhereTheLayoutSays() {
    let windows = windows()
    let anchor = CGRect(x: 1400, y: 900, width: 0, height: 0)
    let frames = windows.show(
      levels([8, nil]), anchor: anchor, screen: Self.screen, theme: ShelfTheme(),
      cornerRadius: 12, allowsKey: true, onPress: { _, _ in })
    #expect(windows.panels.count == 2)
    #expect(windows.panels.map(\.frame) == frames)
    #expect(shown.visible.count == 2)
    // Near the right edge: the submenu is on the left of the menu.
    #expect(frames[1].maxX == frames[0].minX + ToteMenuMetrics.submenuOverlap)
    // The submenu closes: its panel hides, the top level stays.
    windows.show(
      levels([4]), anchor: anchor, screen: Self.screen, theme: ShelfTheme(), cornerRadius: 12,
      allowsKey: true, onPress: { _, _ in })
    #expect(shown.visible == [ObjectIdentifier(windows.panels[0])])
    windows.hide()
    for fade in shown.fades { fade() }
    #expect(shown.visible.isEmpty)
  }

  /// UI review round 1: the menu fades out over 0.15 s when it closes, as
  /// a macOS menu does after a pick. During the fade it can no longer take
  /// key (B1) or the mouse (a click goes through to what is under it).
  @Test func closingFadesThenHides() {
    let windows = windows()
    windows.show(
      levels([8, nil]), anchor: .zero, screen: Self.screen, theme: ShelfTheme(),
      cornerRadius: 12, allowsKey: true, onPress: { _, _ in })
    windows.hide()
    #expect(shown.fades.count == 2)
    #expect(shown.visible.count == 2)
    #expect(windows.panels.allSatisfy { !$0.canBecomeKey && $0.ignoresMouseEvents })
    // A second close while fading starts nothing new.
    windows.hide()
    #expect(shown.fades.count == 2)
    for fade in shown.fades { fade() }
    #expect(shown.visible.isEmpty)
  }

  /// A menu that opens again during the fade (a right click on another
  /// card) stays: the old fade's end does not hide it.
  @Test func openingDuringTheFadeKeepsTheMenu() {
    let windows = windows()
    let show = {
      _ = windows.show(
        self.levels([nil]), anchor: .zero, screen: Self.screen, theme: ShelfTheme(),
        cornerRadius: 12, allowsKey: true, onPress: { _, _ in })
    }
    show()
    windows.hide()
    show()
    for fade in shown.fades { fade() }
    #expect(shown.visible == [ObjectIdentifier(windows.panels[0])])
    #expect(!windows.panels[0].ignoresMouseEvents)
    #expect(windows.panels[0].canBecomeKey)
  }

  /// B1's rule: a menu panel may become key only while the shelf may, and
  /// a hidden one never.
  @Test func menuPanelsTakeKeyOnlyWhileTheShelfMay() {
    let windows = windows()
    windows.show(
      levels([nil]), anchor: .zero, screen: Self.screen, theme: ShelfTheme(), cornerRadius: 12,
      allowsKey: false, onPress: { _, _ in })
    #expect(!windows.panels[0].canBecomeKey)
    windows.show(
      levels([nil]), anchor: .zero, screen: Self.screen, theme: ShelfTheme(), cornerRadius: 12,
      allowsKey: true, onPress: { _, _ in })
    #expect(windows.panels[0].canBecomeKey)
    windows.hide()
    #expect(!windows.panels[0].canBecomeKey)
  }

  /// B1's paste wait: a key menu panel is Tote holding key focus, so a
  /// paste's Cmd+V waits for it like for the shelf panel.
  @Test func aKeyMenuPanelCountsForThePasteWait() {
    let windows = windows()
    let controller = NotchWindowController(
      model: NotchModel(scheduler: TaskNotchScheduler()), settings: NotchScreenSettings(),
      shelf: nil, resources: nil, menuWindows: windows)
    windows.show(
      levels([nil]), anchor: .zero, screen: Self.screen, theme: ShelfTheme(), cornerRadius: 12,
      allowsKey: true, onPress: { _, _ in })
    #expect(!controller.holdsKeyFocus)
    shown.key.insert(ObjectIdentifier(windows.panels[0]))
    #expect(windows.holdsKeyFocus)
    #expect(controller.holdsKeyFocus)
  }

  /// Review round 1 (finding 3): the controller gives the menu panels the
  /// shelf's own key rule, `NotchModel.allowsKey(on:)` (B1). A shelf a drag
  /// opened (R2b) may not take key, so neither may its menu; after the
  /// shortcut it may; a closed notch hides the menu and clears its frames.
  @Test func theControllerGivesTheMenuTheShelfsKeyRule() async throws {
    let laptop = NotchKeyAbilityTests.laptop
    let notch = NotchModel(scheduler: TaskNotchScheduler())
    notch.update(screens: [laptop], settings: NotchScreenSettings())
    let shelf = ShelfModel(
      source: StaticShelfSource(ShelfFixtures.items), now: { ShelfFixtures.now },
      calendar: ShelfFixtures.calendar)
    shelf.opened()
    await shelf.settle()
    let windows = windows()
    let anchor = CGRect(x: 600, y: 800, width: 0, height: 0)
    func present() {
      NotchWindowController.presentCardMenu(of: shelf, notch: notch, in: windows) { _, _ in anchor }
    }

    notch.openForDrag(on: laptop.id)
    shelf.openCardMenu(for: 2, at: .point(anchor.origin))
    present()
    #expect(windows.shownCount == 1)
    #expect(!windows.panels[0].canBecomeKey)
    #expect(shelf.cardMenu?.state.frames == [windows.panels[0].frame])

    notch.openFromShortcut(pointerAt: CGPoint(x: 700, y: 900))
    present()
    #expect(windows.panels[0].canBecomeKey)

    notch.escape()
    present()
    #expect(windows.shownCount == 0)
    #expect(!windows.panels[0].canBecomeKey)
  }

  /// The menu panel is above the notch, takes the mouse everywhere on it,
  /// and never activates Tote.
  @Test func theMenuPanelSitsAboveTheNotchAndTakesTheMouse() {
    let windows = windows()
    windows.show(
      levels([nil]), anchor: .zero, screen: Self.screen, theme: ShelfTheme(), cornerRadius: 12,
      allowsKey: true, onPress: { _, _ in })
    let notch = NotchPanel(frame: .zero)
    let panel = windows.panels[0]
    #expect(panel.level.rawValue > notch.level.rawValue)
    #expect(!panel.ignoresMouseEvents)
    #expect(panel.styleMask.contains(.nonactivatingPanel))
    #expect(!panel.canBecomeMain)
  }

  /// Keys typed in a key menu panel reach the shelf's early handler.
  @Test func keysInAMenuPanelReachTheMenu() {
    let windows = windows()
    var keys: [ShelfKeyPress] = []
    windows.onKeyFirst = {
      keys.append($0)
      return true
    }
    windows.show(
      levels([nil]), anchor: .zero, screen: Self.screen, theme: ShelfTheme(), cornerRadius: 12,
      allowsKey: true, onPress: { _, _ in })
    windows.panels[0].sendEvent(ShelfKeyEventTests.event(code: 125, "\u{F701}", [.function]))
    #expect(keys == [ShelfKeyPress(.down)])
  }

  // MARK: VoiceOver

  @Test func voiceOverReadsAMenuOfMenuItems() throws {
    var pressed: [Int] = []
    let content = ToteMenuContentView(
      level: ToteMenuLevelView(
        level: ToteMenuState(menu: Self.menu, highlights: [8, nil]).levels[1],
        theme: ShelfTheme(), cornerRadius: 12))
    content.onPress = { pressed.append($0) }
    content.frame = CGRect(x: 0, y: 0, width: 180, height: 120)
    #expect(content.isAccessibilityElement())
    #expect(content.accessibilityRole() == .menu)
    let rows = try #require(content.accessibilityChildren() as? [ToteMenuRowElement])
    // The separator is not a row for VoiceOver.
    #expect(rows.map { $0.accessibilityLabel() } == ["Brand", "Replies", "New Category…"])
    #expect(rows.allSatisfy { $0.accessibilityRole() == .menuItem })
    #expect(rows[0].accessibilityValue() as? String == "checked")
    #expect(rows[1].accessibilityValue() == nil)
    #expect(rows[2].accessibilityFrameInParentSpace().height == ToteMenuMetrics.rowHeight)
    #expect(rows[2].accessibilityPerformPress())
    #expect(pressed == [3])
  }

  @Test func voiceOverHearsDisabledLitAndSubmenuRows() throws {
    let content = ToteMenuContentView(
      level: ToteMenuLevelView(
        level: ToteMenuState(menu: Self.menu, highlights: [2]).levels[0],
        theme: ShelfTheme(), cornerRadius: 12))
    let rows = try #require(content.accessibilityChildren() as? [ToteMenuRowElement])
    let disabled = try #require(rows.first { $0.accessibilityLabel() == "Disabled" })
    #expect(!disabled.isAccessibilityEnabled())
    #expect(!disabled.accessibilityPerformPress())
    let pasteAs = try #require(rows.first { $0.accessibilityLabel() == "Paste As" })
    #expect(pasteAs.isAccessibilitySelected())
    #expect(pasteAs.accessibilityHelp() == "Submenu")
  }

  // MARK: anchor

  @Test func theThreeDotsAreFoundByTheirCard() {
    let root = NSView()
    let other = MenuAnchorView()
    other.clipID = 1
    let wanted = MenuAnchorView()
    wanted.clipID = 2
    let middle = NSView()
    middle.addSubview(wanted)
    root.addSubview(other)
    root.addSubview(middle)
    #expect(MenuAnchorView.find(2, in: root) === wanted)
    #expect(MenuAnchorView.find(3, in: root) == nil)
    #expect(wanted.hitTest(.zero) == nil)
  }
}

/// The panel's early look at events (item R4a): keys before the search
/// field, and a right click that opens Tote's menu. Events are made in the
/// test and handed in; no real key or mouse is used.
@MainActor @Suite struct NotchPanelMenuEventTests {
  static func mouse(_ type: NSEvent.EventType, at point: CGPoint, flags: NSEvent.ModifierFlags = [])
    -> NSEvent
  {
    NSEvent.mouseEvent(
      with: type, location: point, modifierFlags: flags, timestamp: 0, windowNumber: 0,
      context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
  }

  @Test func aRightClickGoesToTheMenuAtItsScreenPoint() {
    let panel = NotchPanel(frame: CGRect(x: 300, y: 600, width: 400, height: 300))
    var points: [CGPoint] = []
    panel.onRightClick = {
      points.append($0)
      return true
    }
    panel.sendEvent(Self.mouse(.rightMouseDown, at: CGPoint(x: 10, y: 20)))
    panel.sendEvent(Self.mouse(.leftMouseDown, at: CGPoint(x: 30, y: 40), flags: .control))
    #expect(points == [CGPoint(x: 310, y: 620), CGPoint(x: 330, y: 640)])
  }

  @Test func aPlainClickIsNotARightClick() {
    #expect(!NotchPanel.isRightClick(Self.mouse(.leftMouseDown, at: .zero)))
    #expect(NotchPanel.isRightClick(Self.mouse(.rightMouseDown, at: .zero)))
  }

  /// Esc with the menu open closes the menu and stops there: the panel's
  /// own Esc (which closes the notch) never runs.
  @Test func escWithTheMenuOpenClosesOnlyTheMenu() async {
    let model = ShelfModel(
      source: StaticShelfSource(ShelfFixtures.items), now: { ShelfFixtures.now },
      calendar: ShelfFixtures.calendar)
    model.opened()
    await model.settle()
    let panel = NotchPanel(frame: .zero)
    var escapes = 0
    panel.onEscape = { escapes += 1 }
    panel.onKeyFirst = { model.handleBeforeText($0) }
    panel.onKey = { model.handle($0) }
    model.openCardMenu(for: 2, at: .moreButton)
    panel.sendEvent(ShelfKeyEventTests.event(code: 53, "\u{1B}"))
    #expect(model.cardMenu == nil)
    #expect(escapes == 0)
    // With no menu, the early look lets Esc go on to the panel's own
    // handler (AppKit's next step, called here by hand), as before.
    #expect(!model.handleBeforeText(ShelfKeyPress(.escape)))
    panel.keyDown(with: ShelfKeyEventTests.event(code: 53, "\u{1B}"))
    #expect(escapes == 1)
  }

  /// Ctrl+Return through the panel opens the selected card's menu.
  @Test func controlReturnThroughThePanelOpensTheMenu() async {
    let model = ShelfModel(
      source: StaticShelfSource(ShelfFixtures.items), now: { ShelfFixtures.now },
      calendar: ShelfFixtures.calendar)
    model.opened()
    await model.settle()
    let panel = NotchPanel(frame: .zero)
    panel.onKeyFirst = { model.handleBeforeText($0) }
    var pasted = false
    panel.onKey = {
      pasted = $0.key == .enter
      return true
    }
    panel.sendEvent(ShelfKeyEventTests.event(code: 36, "\r", [.control]))
    #expect(model.cardMenu?.clipID == model.selection)
    #expect(!pasted)
  }
}
