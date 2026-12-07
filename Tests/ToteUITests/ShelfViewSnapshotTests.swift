import AppKit
import SnapshotTesting
import SwiftUI
import Testing

@testable import ToteCore
@testable import ToteUI

/// The whole open shelf inside the notch shape (BUILD_PLAN S10): cards,
/// loading, empty, no results, failed, a chip filter, and the pill on a
/// screen without a notch. References live in
/// `__Snapshots__/ShelfViewSnapshotTests/`. Record on purpose only.
@MainActor @Suite struct ShelfViewSnapshotTests {
  static let categories = [
    ClipCategory(id: 1, name: "Brand", position: 0),
    ClipCategory(id: 2, name: "Replies", position: 1),
    ClipCategory(id: 3, name: "Snippets", position: 2),
  ]

  /// A host with a quick note action, as DESIGN.md section 5 lists it, so
  /// the quick note button shows (S16 hides it for a host without one).
  /// It takes text and images; the hovered link card offers no action.
  static let hostActions = [
    ShelfHostAction(id: "quick-note", label: "Quick note", kinds: [.text, .image])
  ]

  private func model(_ source: StaticShelfSource) -> ShelfModel {
    let model = ShelfModel(
      source: source, now: { ShelfFixtures.now }, calendar: ShelfFixtures.calendar)
    model.hostActions = Self.hostActions
    return model
  }

  private func loaded(
    _ items: [ShelfItem] = ShelfFixtures.items, fails: Bool = false
  ) async -> ShelfModel {
    let model = model(StaticShelfSource(items, categories: Self.categories, fails: fails))
    model.opened()
    await model.settle()
    return model
  }

  private func assertShelf(
    _ model: ShelfModel, named name: String,
    screen: ScreenInfo = NotchViewSnapshotTests.notchScreen,
    style: NotchStyle = .notch
  ) {
    let geometry = NotchGeometry.make(for: screen, style: style)
    let cameraWidth = style == .notch ? geometry.outline(for: .closed).body.width : 0
    let view = NotchView(geometry: geometry, phase: .open) {
      ShelfView(model: model, cameraWidth: cameraWidth, resources: ShelfFixtures.resources)
    }
    .background(Color(white: 0.82))
    assertSnapshot(
      of: SnapshotRenderer.image(of: view, size: geometry.canvas(for: .shelf).size),
      as: .image(precision: 1, perceptualPrecision: 0.98), named: name, testName: "shelf")
  }

  @Test func cards() async {
    let model = await loaded()
    // The second card selected with the keyboard, the pointer on the third.
    model.handle(ShelfKeyPress(.right))
    model.hover(3, inside: true)
    assertShelf(model, named: "notch-cards")
  }

  @Test func loading() {
    let model = model(StaticShelfSource(ShelfFixtures.items))
    model.opened()
    #expect(model.display == .loading)
    assertShelf(model, named: "notch-loading")
  }

  @Test func empty() async {
    let model = await loaded([])
    #expect(model.display == .empty)
    assertShelf(model, named: "notch-empty")
  }

  @Test func noResults() async {
    let model = await loaded()
    model.searchText = "zebra"
    await model.settle()
    #expect(model.display == .noResults)
    assertShelf(model, named: "notch-no-results")
  }

  @Test func failed() async {
    let model = await loaded(fails: true)
    #expect(model.display == .failed)
    assertShelf(model, named: "notch-failed")
  }

  @Test func filteredByKind() async {
    let model = await loaded()
    model.pick(kind: .color)
    await model.settle()
    assertShelf(model, named: "notch-kind-filter")
  }

  @Test func searchText() async {
    let model = await loaded()
    model.perform(.focusSearch(typing: "ship"))
    await model.settle()
    assertShelf(model, named: "notch-search")
  }

  @Test func pill() async {
    let model = await loaded()
    assertShelf(
      model, named: "pill-cards", screen: NotchViewSnapshotTests.pillScreen, style: .pill)
  }
}
