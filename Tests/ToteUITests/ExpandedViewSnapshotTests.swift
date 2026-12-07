import AppKit
import SnapshotTesting
import SwiftUI
import Testing

@testable import ToteCore
@testable import ToteUI

/// The expanded view and the category editor (BUILD_PLAN S12): the grid
/// in the notch and in the pill, loading, empty, chips with colours, the
/// editor in each state, and worst-case names. References live in
/// `__Snapshots__/ExpandedViewSnapshotTests/`. Record on purpose only.
@MainActor @Suite struct ExpandedViewSnapshotTests {
  /// Our own names and colours (not the reference screenshot's).
  static let categories = [
    ClipCategory(id: 1, name: "Brand", position: 0, color: .teal),
    ClipCategory(id: 2, name: "Replies", position: 1),
    ClipCategory(id: 3, name: "Snippets", position: 2, color: .orange),
  ]

  /// The S10 fixtures, with the link pinned and the text in Brand.
  static var items: [ShelfItem] {
    var items = ShelfFixtures.items
    items[2].clip.isPinned = true
    items[1].categoryIDs = [1]
    return items
  }

  /// 32 characters each (the longest name allowed), wide letters.
  static let longNames: [ClipCategory] = (1...8).map { index in
    ClipCategory(
      id: Int64(index), name: String(repeating: "W", count: 31) + "\(index)", position: index,
      color: CategoryColor.allCases[index % CategoryColor.allCases.count])
  }

  private func loaded(
    _ items: [ShelfItem] = Self.items, categories: [ClipCategory] = Self.categories,
    expanded: Bool = true
  ) async -> ShelfModel {
    let model = ShelfModel(
      source: StaticShelfSource(items, categories: categories),
      now: { ShelfFixtures.now }, calendar: ShelfFixtures.calendar)
    // A host with a quick note action (S16), so the quick note button shows
    // as it did when these were recorded.
    model.hostActions = ShelfViewSnapshotTests.hostActions
    model.opened()
    await model.settle()
    if expanded { model.use(.expand) }
    return model
  }

  private func assertNotch(
    _ model: ShelfModel, named name: String,
    screen: ScreenInfo = NotchViewSnapshotTests.notchScreen, style: NotchStyle = .notch
  ) {
    let geometry = NotchGeometry.make(for: screen, style: style)
    let cameraWidth = style == .notch ? geometry.outline(for: .closed).body.width : 0
    let view = NotchView(geometry: geometry, phase: .open, size: model.size) {
      ShelfView(model: model, cameraWidth: cameraWidth, resources: ShelfFixtures.resources)
    }
    .background(Color(white: 0.82))
    assertSnapshot(
      of: SnapshotRenderer.image(of: view, size: geometry.canvas(for: model.size).size),
      as: .image(precision: 1, perceptualPrecision: 0.98), named: name, testName: "expanded")
  }

  // MARK: grid

  @Test func grid() async {
    let model = await loaded()
    // The second card selected with the keyboard, the pointer on the third.
    model.handle(ShelfKeyPress(.right))
    model.hover(3, inside: true)
    #expect(model.size == .expanded)
    assertNotch(model, named: "notch-grid")
  }

  @Test func gridMovedDownARow() async {
    let model = await loaded()
    model.gridColumns = 3
    model.handle(ShelfKeyPress(.down))
    #expect(model.selection == 4)
    assertNotch(model, named: "notch-grid-row-down")
  }

  @Test func pill() async {
    let model = await loaded()
    assertNotch(
      model, named: "pill-grid", screen: NotchViewSnapshotTests.pillScreen, style: .pill)
  }

  @Test func loading() {
    let model = ShelfModel(
      source: StaticShelfSource(Self.items), now: { ShelfFixtures.now },
      calendar: ShelfFixtures.calendar)
    model.hostActions = ShelfViewSnapshotTests.hostActions
    model.opened()
    model.use(.expand)
    #expect(model.display == .loading)
    assertNotch(model, named: "notch-grid-loading")
  }

  @Test func empty() async {
    let model = await loaded([])
    #expect(model.display == .empty)
    assertNotch(model, named: "notch-grid-empty")
  }

  // MARK: editor

  @Test func newCategoryInTheShelf() async {
    let model = await loaded(expanded: false)
    model.tap(.newCategory)
    assertNotch(model, named: "notch-editor-new")
  }

  @Test func editCategory() async {
    let model = await loaded()
    model.editCategory(1)
    model.setEditorName("Brand kit")
    model.setEditorColor(.purple)
    assertNotch(model, named: "notch-editor-edit")
  }

  @Test func nameTaken() async {
    let model = await loaded(expanded: false)
    model.newCategory()
    model.setEditorName("replies")
    model.saveEditor()
    #expect(model.editor?.problem == .name(.taken))
    assertNotch(model, named: "notch-editor-taken")
  }

  @Test func deleteQuestion() async {
    let model = await loaded(expanded: false)
    model.deleteCategory(3)
    assertNotch(model, named: "notch-editor-delete")
  }

  // MARK: worst case

  @Test func longCategoryNames() async {
    let model = await loaded(categories: Self.longNames)
    assertNotch(model, named: "notch-worst-chips")
  }

  @Test func longNameInTheEditor() async {
    let model = await loaded(categories: Self.longNames, expanded: false)
    model.deleteCategory(1)
    model.escape()
    model.setEditorName(String(repeating: "W", count: 40))
    model.saveEditor()
    #expect(model.editor?.problem == .name(.tooLong))
    assertNotch(model, named: "notch-worst-editor")
  }

  @Test func longNameInTheDeleteQuestion() async {
    let model = await loaded(categories: Self.longNames, expanded: false)
    model.deleteCategory(2)
    assertNotch(model, named: "notch-worst-delete")
  }
}
