import AppKit
import Foundation
import Testing

@testable import ToteCore
@testable import ToteUI

/// The chips and the preview buttons open Tote's own menu (item R4b), each
/// its own, and the controller shows it in the menu panels like the card
/// menu. The views cannot be clicked in a test, so this opens what each
/// button holds, as the button does.
@MainActor @Suite struct ControlMenuWiringTests {
  final class Recorder { var actions: [ShelfAction] = [] }

  let recorder = Recorder()
  let model: ShelfModel

  init() {
    model = ShelfModel(
      source: StaticShelfSource(ShelfFixtures.items, categories: ShelfViewSnapshotTests.categories),
      preview: PreviewSource(), now: { ShelfFixtures.now }, calendar: ShelfFixtures.calendar)
    model.onAction = { [recorder] in recorder.actions.append($0) }
  }

  /// Every clip's details: text, in category 1.
  final class PreviewSource: ClipPreviewSource {
    func preview(of id: Clip.ID) async throws -> ClipPreviewDetail {
      ClipPreviewDetail(text: "clip \(id)", textLength: 6, categoryIDs: [1])
    }
    func setCategory(_ categoryID: ClipCategory.ID, member: Bool, clipID: Clip.ID) async throws {}
  }

  static let actions = ["a", "b", "c"].map {
    ShelfHostAction(id: $0, label: "Send to \($0)", kinds: nil)
  }

  private func open() async {
    model.hostActions = Self.actions
    model.opened()
    await model.settle()
  }

  // MARK: chips

  @Test func eachChipOpensItsOwnMenuUnderIt() async throws {
    await open()
    let category = try #require(
      model.chips.first { if case .category = $0 { true } else { false } })
    guard case .category(let id, _) = category else { return }
    for chip in model.chips {
      let menu = ChipRow.menu(of: chip, in: model)
      switch chip {
      case .types: #expect(menu?.owner == .types)
      case .category(let chipID, _): #expect(menu?.owner == .category(chipID))
      default: #expect(menu == nil)
      }
      #expect(menu.map { $0.model === model } ?? true)
    }
    ChipRow.menu(of: .types, in: model)?.open()
    #expect(model.controlMenu?.owner == .types)
    #expect(model.controlMenu?.anchor == .control)
    #expect(model.controlMenu?.state.highlights == [nil])
    ChipRow.menu(of: category, in: model)?.open(fromKeyboard: true)
    #expect(model.controlMenu?.owner == .category(id))
    #expect(model.controlMenu?.state.highlights == [0])
    #expect(recorder.actions.isEmpty)
    #expect(model.filter == .all)
    #expect(model.editor == nil)
  }

  // MARK: the preview panel

  /// The preview's buttons open the menus of the clip it shows; its
  /// labelled host buttons still pick through `pick`.
  @Test func thePreviewOpensItsOwnMenusForItsClip() async throws {
    await open()
    model.togglePreview(of: 2)
    await model.settle()
    let preview = try #require(model.preview.state)
    let view = PreviewHostView.previewView(preview, shelf: model, theme: ShelfTheme())
    let menus = try #require(view.menus)
    #expect(menus.actions.owner == .previewActions(2))
    #expect(menus.categories.owner == .previewCategories(2))
    #expect(menus.actions.model === model && menus.categories.model === model)

    menus.actions.open()
    #expect(model.controlMenu?.owner == .previewActions(2))
    #expect(model.controlMenu?.state.menu.items.map(\.title) == ["Send to c"])
    // "Send to the app" picks with the previewed clip, through `pick`.
    model.handleBeforeText(ShelfKeyPress(.down))
    model.handleBeforeText(ShelfKeyPress(.enter))
    #expect(recorder.actions == [.host(actionID: "c", clipID: 2)])

    menus.categories.open()
    #expect(model.controlMenu?.owner == .previewCategories(2))
    #expect(model.controlMenu?.state.menu.items.first?.isChecked == true)

    view.onPick("a")
    #expect(recorder.actions.last == .host(actionID: "a", clipID: 2))
  }

  // MARK: the controller

  /// A chip's or the preview's menu goes in the same panels as the card
  /// menu, with the shelf's key rule, and its frames go back to the shelf
  /// and the notch.
  @Test func theControllerShowsAControlMenu() async throws {
    let laptop = NotchKeyAbilityTests.laptop
    let notch = NotchModel(scheduler: TaskNotchScheduler())
    notch.update(screens: [laptop], settings: NotchScreenSettings())
    await open()
    let shown = ToteMenuWindowsTests.Shown()
    let windows = ToteMenuWindows(
      presenter: .init(
        show: { shown.visible.insert(ObjectIdentifier($0)) },
        hide: { shown.visible.remove(ObjectIdentifier($0)) },
        fadeOut: { _, done in done() }),
      isKey: { _ in false })
    let anchor = CGRect(x: 600, y: 800, width: 60, height: 28)
    var anchored: [OpenMenu] = []
    func present() {
      NotchWindowController.presentMenu(of: model, notch: notch, in: windows) { menu, _ in
        anchored.append(menu)
        return anchor
      }
    }

    notch.openForDrag(on: laptop.id)
    model.openControlMenu(.types, at: .control)
    present()
    #expect(windows.shownCount == 1)
    // A require, so a menu that never shows fails here instead of crashing
    // the run on an empty panel list.
    let panel = try #require(windows.panels.first)
    #expect(!panel.canBecomeKey)
    let frame = panel.frame
    #expect(frame.minX == anchor.minX)
    #expect(frame.maxY == anchor.minY - ToteMenuMetrics.anchorGap)
    #expect(model.controlMenu?.state.frames == [frame])
    // The anchor is asked for the types menu (before its frames are set).
    guard case .control(let asked) = anchored.last else {
      Issue.record("no control menu anchored")
      return
    }
    #expect(asked.owner == .types && asked.anchor == .control)

    notch.openFromShortcut(pointerAt: CGPoint(x: 700, y: 900))
    present()
    #expect(panel.canBecomeKey)

    model.closeControlMenu()
    present()
    #expect(windows.shownCount == 0)
    #expect(!panel.canBecomeKey)
  }

  /// The controller looks for a control's probe by its owner, so the menu
  /// opens under that control and not another.
  @Test func aProbeIsFoundByItsOwner() {
    let root = NSView()
    let types = ControlMenuAnchorView()
    types.owner = .types
    let chip = ControlMenuAnchorView()
    chip.owner = .category(1)
    let nested = NSView()
    nested.addSubview(chip)
    root.addSubview(types)
    root.addSubview(nested)
    #expect(ControlMenuAnchorView.find(.category(1), in: root) === chip)
    #expect(ControlMenuAnchorView.find(.types, in: root) === types)
    #expect(ControlMenuAnchorView.find(.category(2), in: root) == nil)
    #expect(chip.hitTest(.zero) == nil)
  }
}
