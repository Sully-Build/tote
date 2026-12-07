import AppKit
import SnapshotTesting
import SwiftUI
import Testing

@testable import ToteCore
@testable import ToteUI

/// The message after a tool (R10, user decision Q15) at the right end of
/// the first day header line: in the shelf, in the pill, in the expanded
/// view, and next to the undo bar. The newest card is selected, as after a
/// tool reopens the shelf. References live in
/// `__Snapshots__/ShelfToolMessageSnapshotTests/`. Record on purpose only.
@MainActor @Suite struct ShelfToolMessageSnapshotTests {
  typealias Still = ShelfUndoBarSnapshotTests

  /// The S10 fixtures, opened, with a clock that never fires, so the
  /// message stays for the picture.
  private func shelf(expanded: Bool = false) async -> ShelfModel {
    let model = ShelfModel(
      source: StaticShelfSource(ShelfFixtures.items, categories: ShelfViewSnapshotTests.categories),
      deleter: Still.Deleter(), scheduler: Still.StillScheduler(), now: { ShelfFixtures.now },
      calendar: ShelfFixtures.calendar)
    model.hostActions = ShelfViewSnapshotTests.hostActions
    model.opened()
    await model.settle()
    if expanded { model.use(.expand) }
    return model
  }

  private func assertNotch(
    _ model: ShelfModel, named name: String, testName: String,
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
      as: .image(precision: 1, perceptualPrecision: 0.98), named: name, testName: testName)
  }

  @Test func refusedOnTheNotch() async {
    let model = await shelf()
    model.showMessage(for: .skipped(.paused))
    #expect(model.shownToolMessage?.detail == "Tote is paused")
    assertNotch(model, named: "notch-refused", testName: "shelf")
  }

  @Test func noTextOnThePill() async {
    let model = await shelf()
    model.showMessage(for: .noText)
    assertNotch(
      model, named: "pill-no-text", testName: "shelf", screen: NotchViewSnapshotTests.pillScreen,
      style: .pill)
  }

  /// The longest reason line, in the expanded grid.
  @Test func failedInTheExpandedView() async {
    let model = await shelf(expanded: true)
    model.showMessage(for: .failed(.capture))
    #expect(model.size == .expanded)
    assertNotch(model, named: "notch-failed", testName: "expanded")
  }

  /// The longest line next to the undo bar on the pill (UI review round 1):
  /// pins the room left of the pair, so longer words cannot creep over
  /// "Today" unseen.
  @Test func longestLineNextToTheUndoBarOnThePill() async {
    let model = await shelf()
    model.handle(ShelfKeyPress(.right))
    model.handle(ShelfKeyPress(.deleteBackward, modifiers: .command))
    await model.settle()
    model.showMessage(for: .failed(.capture))
    #expect(model.undo != nil)
    assertNotch(
      model, named: "pill-longest-with-undo", testName: "shelf",
      screen: NotchViewSnapshotTests.pillScreen, style: .pill)
  }

  /// Both bars at once, on the narrowest shelf (the pill): the message
  /// sits left of "Deleted · Undo", and the selected card stays clear.
  @Test func nextToTheUndoBarOnThePill() async {
    let model = await shelf()
    model.handle(ShelfKeyPress(.right))
    model.handle(ShelfKeyPress(.deleteBackward, modifiers: .command))
    await model.settle()
    model.showMessage(for: .storedNotCopied(1))
    #expect(model.undo != nil)
    assertNotch(
      model, named: "pill-with-undo", testName: "shelf",
      screen: NotchViewSnapshotTests.pillScreen, style: .pill)
  }
}
