import AppKit
import SnapshotTesting
import SwiftUI
import Testing

@testable import ToteCore
@testable import ToteUI

/// R4b review round 1 fixes, through the AppKit layer: the types chip and
/// the preview's buttons open their menu on the press (R7's hold, drag,
/// release), the panels are connected in one tested place, each menu
/// opens under its own control, and the button of an open menu draws lit.
/// Events are made in the test and handed to panels never shown.
@MainActor @Suite struct ControlMenuPanelTests {
  final class Passed { var events: [NSEvent.EventType] = [] }
  final class Recorder { var actions: [ShelfAction] = [] }

  let recorder = Recorder()
  let model: ShelfModel
  let notch = NotchModel(scheduler: TaskNotchScheduler())

  init() {
    model = ShelfModel(
      source: StaticShelfSource(ShelfFixtures.items, categories: ShelfViewSnapshotTests.categories),
      preview: ControlMenuWiringTests.PreviewSource(), now: { ShelfFixtures.now },
      calendar: ShelfFixtures.calendar)
    model.onAction = { [recorder] in recorder.actions.append($0) }
    model.menuScheduler = MenuHoldDragTests.StillScheduler()
  }

  private func open() async {
    model.hostActions = ControlMenuWiringTests.actions
    model.opened()
    await model.settle()
  }

  private func preview() async {
    await open()
    model.togglePreview(of: 2)
    await model.settle()
  }

  static func mouse(_ type: NSEvent.EventType, at point: CGPoint, flags: NSEvent.ModifierFlags = [])
    -> NSEvent
  {
    NotchPanelMenuEventTests.mouse(type, at: point, flags: flags)
  }

  /// A panel at (300, 600) whose content holds a probe of `owner` at
  /// (100, 50), 60 x 28.
  func panel(with owners: [ControlMenu.Owner], isPreview: Bool = false) -> NotchPanel {
    let panel = NotchPanel(frame: CGRect(x: 300, y: 600, width: 400, height: 300))
    let content = NSView(frame: CGRect(x: 0, y: 0, width: 400, height: 300))
    for (index, owner) in owners.enumerated() {
      let probe = ControlMenuAnchorView(
        frame: CGRect(x: 100 + CGFloat(index) * 80, y: 50, width: 60, height: 28))
      probe.owner = owner
      content.addSubview(probe)
    }
    panel.contentView = content
    NotchWindowController.connect(panel, notch: notch, shelf: model, isPreview: isPreview)
    return panel
  }

  // MARK: the press (R7's rule on every moved menu)

  /// A plain press on the types chip opens its menu on the button-down,
  /// under the chip; the press, its drag and its release stay off the
  /// views (no SwiftUI button action, no second open).
  @Test func theTypesChipOpensOnThePress() async {
    await open()
    let panel = panel(with: [.types])
    let passed = Passed()
    panel.onPassOn = { passed.events.append($0.type) }
    panel.sendEvent(Self.mouse(.leftMouseDown, at: CGPoint(x: 110, y: 60)))
    #expect(model.controlMenu?.owner == .types)
    #expect(model.controlMenu?.anchor == .control)
    panel.sendEvent(Self.mouse(.leftMouseDragged, at: CGPoint(x: 110, y: 20)))
    panel.sendEvent(Self.mouse(.leftMouseUp, at: CGPoint(x: 110, y: 20)))
    #expect(passed.events.isEmpty)
  }

  /// A plain press on a category chip filters, as before: it goes on to
  /// the chip and opens no menu.
  @Test func aCategoryChipPressGoesOn() async {
    await open()
    let panel = panel(with: [.category(1)])
    let passed = Passed()
    panel.onPassOn = { passed.events.append($0.type) }
    panel.sendEvent(Self.mouse(.leftMouseDown, at: CGPoint(x: 110, y: 60)))
    panel.sendEvent(Self.mouse(.leftMouseUp, at: CGPoint(x: 110, y: 60)))
    #expect(model.openMenu == nil)
    #expect(passed.events == [.leftMouseDown, .leftMouseUp])
  }

  /// A category chip's right click opens its menu on the press too, at the
  /// pointer, and keeps the press from the views.
  @Test func aCategoryChipRightClickOpensOnThePress() async {
    await open()
    let panel = panel(with: [.category(1)])
    let passed = Passed()
    panel.onPassOn = { passed.events.append($0.type) }
    model.hoverChip(.category(id: 1, name: "Brand"), inside: true)
    panel.sendEvent(Self.mouse(.rightMouseDown, at: CGPoint(x: 110, y: 60)))
    #expect(model.controlMenu?.owner == .category(1))
    #expect(model.controlMenu?.anchor == .point(CGPoint(x: 410, y: 660)))
    panel.sendEvent(Self.mouse(.rightMouseUp, at: CGPoint(x: 110, y: 60)))
    #expect(passed.events.isEmpty)
  }

  /// The preview panel: a press on "…" or the folder opens that menu on
  /// the press. It has no card menu (no right click, no dots).
  @Test func thePreviewButtonsOpenOnThePress() async {
    await preview()
    let panel = panel(with: [.previewActions(2), .previewCategories(2)], isPreview: true)
    panel.sendEvent(Self.mouse(.leftMouseDown, at: CGPoint(x: 110, y: 60)))
    #expect(model.controlMenu?.owner == .previewActions(2))
    panel.sendEvent(Self.mouse(.leftMouseUp, at: CGPoint(x: 110, y: 60)))
    model.menuPointerDown(at: CGPoint(x: 0, y: 0))
    panel.sendEvent(Self.mouse(.leftMouseDown, at: CGPoint(x: 190, y: 60)))
    #expect(model.controlMenu?.owner == .previewCategories(2))
    #expect(panel.onRightClick == nil)
    #expect(panel.onMoreButtonPress == nil)
  }

  /// A probe that is hidden or cut away by its row takes no press.
  @Test func aControlIsFoundOnlyWhereItShows() throws {
    let panel = panel(with: [.types])
    let content = try #require(panel.contentView)
    #expect(ControlMenuAnchorView.at(CGPoint(x: 159, y: 77), in: content)?.owner == .types)
    #expect(ControlMenuAnchorView.at(CGPoint(x: 161, y: 60), in: content) == nil)
    let probe = try #require(content.subviews.first)
    probe.isHidden = true
    #expect(ControlMenuAnchorView.at(CGPoint(x: 110, y: 60), in: content) == nil)
    probe.isHidden = false
    let clip = NSView(frame: CGRect(x: 100, y: 50, width: 20, height: 28))
    probe.removeFromSuperview()
    probe.frame.origin = .zero
    clip.addSubview(probe)
    content.addSubview(clip)
    #expect(ControlMenuAnchorView.at(CGPoint(x: 110, y: 60), in: content)?.owner == .types)
    #expect(ControlMenuAnchorView.at(CGPoint(x: 140, y: 60), in: content) == nil)
  }

  // MARK: the panels' hooks (R7 review finding 1, R4a X2)

  /// Every hook of the shelf panel reaches the shelf: Esc, keys, the early
  /// keys, the right click, the dots and the control press. The preview
  /// panel has the same except the card menu's.
  @Test func connectSetsEveryHook() async {
    await open()
    let shelfPanel = panel(with: [])
    #expect(shelfPanel.onRightClick != nil)
    #expect(shelfPanel.onMoreButtonPress != nil)
    model.hover(2, inside: true)
    #expect(shelfPanel.onRightClick?(CGPoint(x: 5, y: 5)) == true)
    #expect(model.cardMenu?.clipID == 2)
    #expect(shelfPanel.onKeyFirst?(ShelfKeyPress(.escape)) == true)
    #expect(model.cardMenu == nil)
    #expect(shelfPanel.onMoreButtonPress?(2, CGPoint(x: 5, y: 5)) == true)
    #expect(model.cardMenu?.anchor == .moreButton)
    model.closeCardMenu()
    #expect(shelfPanel.onControlPress?(.types, CGPoint(x: 5, y: 5)) == true)
    #expect(model.controlMenu?.owner == .types)
    model.closeControlMenu()
    let selected = model.selection
    #expect(shelfPanel.onKey?(ShelfKeyPress(.right)) == true)
    #expect(model.selection != selected)

    let previewPanel = panel(with: [], isPreview: true)
    #expect(previewPanel.onKeyFirst?(ShelfKeyPress(.enter, modifiers: .control)) == true)
    #expect(model.cardMenu != nil)
    model.closeCardMenu()
    #expect(previewPanel.onControlPress?(.types, CGPoint(x: 5, y: 5)) == true)
    #expect(previewPanel.onKey != nil && previewPanel.onEscape != nil)
  }

  // MARK: each menu opens under its own control (review finding 1)

  /// The search for a control looks in the shelf panel, then in the
  /// preview panel.
  @Test func theAnchorIsSearchedInBothPanels() {
    let shelfWindow = NSPanel(
      contentRect: CGRect(x: 100, y: 500, width: 400, height: 200), styleMask: .borderless,
      backing: .buffered, defer: true)
    let previewWindow = NSPanel(
      contentRect: CGRect(x: 100, y: 200, width: 400, height: 200), styleMask: .borderless,
      backing: .buffered, defer: true)
    let types = ControlMenuAnchorView(frame: CGRect(x: 10, y: 20, width: 60, height: 28))
    types.owner = .types
    let more = ControlMenuAnchorView(frame: CGRect(x: 300, y: 150, width: 28, height: 28))
    more.owner = .previewActions(2)
    shelfWindow.contentView = NSView(frame: CGRect(x: 0, y: 0, width: 400, height: 200))
    shelfWindow.contentView?.addSubview(types)
    previewWindow.contentView = NSView(frame: CGRect(x: 0, y: 0, width: 400, height: 200))
    previewWindow.contentView?.addSubview(more)
    let shelf = shelfWindow.contentView
    let preview = previewWindow.contentView
    #expect(
      NotchWindowController.controlAnchor(.types, shelf: shelf, preview: preview)
        == CGRect(x: 110, y: 520, width: 60, height: 28))
    #expect(
      NotchWindowController.controlAnchor(.previewActions(2), shelf: shelf, preview: preview)
        == CGRect(x: 400, y: 350, width: 28, height: 28))
    #expect(
      NotchWindowController.controlAnchor(.previewCategories(2), shelf: shelf, preview: preview)
        == nil)
  }

  /// The real chip row and preview view put a probe with the right owner
  /// behind each menu control.
  @Test func eachControlHasItsOwnProbe() async throws {
    await preview()
    let chips = host(
      ChipRow(model: model, theme: ShelfTheme()), size: CGSize(width: 900, height: 40))
    #expect(ControlMenuAnchorView.find(.types, in: chips) != nil)
    for case .category(let id, _) in model.chips {
      #expect(ControlMenuAnchorView.find(.category(id), in: chips) != nil)
    }
    let state = try #require(model.preview.state)
    let previewView = host(
      PreviewHostView.previewView(state, shelf: model, theme: ShelfTheme()),
      size: CGSize(width: 740, height: 340))
    #expect(ControlMenuAnchorView.find(.previewActions(2), in: previewView) != nil)
    #expect(ControlMenuAnchorView.find(.previewCategories(2), in: previewView) != nil)
    #expect(ControlMenuAnchorView.find(.types, in: previewView) == nil)
  }

  private func host(_ view: some View, size: CGSize) -> NSView {
    let window = NSPanel(
      contentRect: CGRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered,
      defer: true)
    let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height))
    host.frame = CGRect(origin: .zero, size: size)
    window.contentView = host
    host.layoutSubtreeIfNeeded()
    return host
  }

  // MARK: the lit button (R4b review 1)

  @Test func eachOpenerKnowsWhenItsMenuIsOpen() async throws {
    await preview()
    let types = try #require(ChipRow.menu(of: .types, in: model))
    let state = try #require(model.preview.state)
    let menus = try #require(
      PreviewHostView.previewView(state, shelf: model, theme: ShelfTheme()).menus)
    let dots = CardMenuOpener(model: model, id: 2)
    model.pressControl(.types, at: .zero)
    #expect(types.isOpen && !menus.actions.isOpen && !dots.isOpen)
    model.pressControl(.previewActions(2), at: .zero)
    #expect(!types.isOpen && menus.actions.isOpen && !menus.categories.isOpen)
    dots.open()
    #expect(dots.isOpen && !menus.actions.isOpen)
    model.closeCardMenu()
    #expect(!dots.isOpen)
  }

  // MARK: snapshots of the lit buttons

  private func assert(_ image: NSImage, named name: String) {
    assertSnapshot(
      of: image, as: .image(precision: 1, perceptualPrecision: 0.98), named: name,
      testName: "lit")
  }

  /// The chip row with the types menu open: the types chip lit.
  @Test func theTypesChipLit() async {
    await open()
    model.pressControl(.types, at: .zero)
    let view = ChipRow(model: model, theme: ShelfTheme()).padding(8).background(Color.black)
    assert(
      SnapshotRenderer.image(of: view, size: CGSize(width: 420, height: 46)), named: "types-chip")
  }

  /// The preview's top row with "…" open: that button lit.
  @Test func thePreviewMoreButtonLit() async throws {
    await preview()
    model.pressControl(.previewActions(2), at: .zero)
    let state = try #require(model.preview.state)
    let view = PreviewHostView.previewView(state, shelf: model, theme: ShelfTheme())
    assert(
      SnapshotRenderer.image(of: view, size: ShelfPreviewSnapshotTests.size),
      named: "preview-more")
  }

  /// A card's three dots with their menu open: lit.
  @Test func theThreeDotsLit() async {
    await open()
    model.hover(2, inside: true)
    model.pressMoreButton(on: 2, at: .zero)
    let view = MoreButton(menu: CardMenuOpener(model: model, id: 2)).padding(6)
      .background(Color(white: 0.2))
    assert(SnapshotRenderer.image(of: view, size: CGSize(width: 40, height: 40)), named: "dots")
  }
}
