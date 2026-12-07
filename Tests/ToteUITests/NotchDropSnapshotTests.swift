import AppKit
import SnapshotTesting
import SwiftUI
import Testing

@testable import ToteCore
@testable import ToteUI

/// Item R2b: the drop target on the notch and on the pill, the refused
/// look, and the shelf after a drop with the new card first and selected.
/// Drawn the way the notch draws them (`NotchContentView` in `NotchView`).
/// References live in `__Snapshots__/NotchDropSnapshotTests/`. Recorded on
/// purpose; a change by accident is a failure.
@MainActor @Suite struct NotchDropSnapshotTests {
  /// A dropped Finder file, newest, on top of the usual fixtures.
  static let dropped = ShelfItem(
    clip: ShelfFixtures.clip(9, .file, nil, age: 5, app: "com.apple.finder"),
    fileNames: ["Invoice March.pdf"], fileCount: 1)

  private func shelf(_ items: [ShelfItem]) async -> ShelfModel {
    let model = ShelfModel(
      source: StaticShelfSource(items), now: { ShelfFixtures.now },
      calendar: ShelfFixtures.calendar)
    model.opened()
    await model.settle()
    return model
  }

  private func assertNotch(
    _ model: ShelfModel, look: NotchDropLook?, named name: String,
    screen: ScreenInfo = NotchViewSnapshotTests.notchScreen, style: NotchStyle = .notch
  ) {
    let geometry = NotchGeometry.make(for: screen, style: style)
    let cameraWidth = style == .notch ? geometry.outline(for: .closed).body.width : 0
    let view = NotchView(geometry: geometry, phase: .open) {
      NotchContentView(
        shelf: model, resources: ShelfFixtures.resources, cameraWidth: cameraWidth, look: look)
    }
    .background(Color(white: 0.82))
    assertSnapshot(
      of: SnapshotRenderer.image(of: view, size: geometry.canvas(for: .shelf).size),
      as: .image(precision: 1, perceptualPrecision: 0.98), named: name, testName: "drop")
  }

  @Test func targetOnTheNotch() async {
    let model = await shelf(ShelfFixtures.items)
    assertNotch(model, look: .target, named: "notch-target")
  }

  @Test func targetOnThePill() async {
    let model = await shelf(ShelfFixtures.items)
    assertNotch(
      model, look: .target, named: "pill-target", screen: NotchViewSnapshotTests.pillScreen,
      style: .pill)
  }

  @Test func refused() async {
    let model = await shelf(ShelfFixtures.items)
    assertNotch(model, look: .refused, named: "notch-refused")
  }

  /// Round 1 fix 1: Tote knows before the drop that it will refuse.
  @Test func willRefuseOnTheNotch() async {
    let model = await shelf(ShelfFixtures.items)
    assertNotch(model, look: .willRefuse(.paused), named: "notch-will-refuse")
  }

  @Test func willRefuseOnThePill() async {
    let model = await shelf(ShelfFixtures.items)
    assertNotch(
      model, look: .willRefuse(.unsupported), named: "pill-will-refuse",
      screen: NotchViewSnapshotTests.pillScreen, style: .pill)
  }

  /// After a stored drop: the user had moved off the first card; the drop
  /// shows the new card first and selected (`ShelfModel.reveal`).
  @Test func shelfAfterADrop() async {
    let model = await shelf([Self.dropped] + ShelfFixtures.items)
    model.handle(ShelfKeyPress(.right))
    model.handle(ShelfKeyPress(.right))
    #expect(model.selection == 2)

    model.reveal(Self.dropped.clip.id)
    await model.settle()

    #expect(model.entries.first?.id == Self.dropped.clip.id)
    #expect(model.selection == Self.dropped.clip.id)
    assertNotch(model, look: nil, named: "notch-after-drop")
  }
}
