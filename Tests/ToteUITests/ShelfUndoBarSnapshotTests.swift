import AppKit
import SnapshotTesting
import SwiftUI
import Testing

@testable import ToteCore
@testable import ToteUI

/// The "Deleted · Undo" bar (R6) after a delete: in the shelf, in the
/// pill, and in the expanded view. The card after the deleted one is
/// selected. References live in `__Snapshots__/ShelfUndoBarSnapshotTests/`.
/// Record on purpose only.
@MainActor @Suite struct ShelfUndoBarSnapshotTests {
  /// Deletes in memory; nothing is stored.
  final class Deleter: ClipDeleteSource {
    func delete(clipID: Clip.ID) async throws -> DeletedClip {
      DeletedClip(id: clipID, contentHash: "h\(clipID)", tables: [], blobHashes: [])
    }
    func restore(_ deleted: DeletedClip) async throws -> Clip.ID { deleted.id }
    func purge(_ deleted: DeletedClip) {}
  }

  /// A clock that never fires, so the bar stays for the picture.
  final class StillScheduler: NotchScheduler {
    final class Handle: NotchCancellable {
      func cancel() {}
    }
    func schedule(after delay: Duration, _ fire: @escaping @MainActor () -> Void)
      -> any NotchCancellable
    {
      Handle()
    }
  }

  /// The S10 fixtures with the second card deleted from the keyboard.
  private func deletedSecondCard(expanded: Bool) async -> ShelfModel {
    let model = ShelfModel(
      source: StaticShelfSource(ShelfFixtures.items, categories: ShelfViewSnapshotTests.categories),
      deleter: Deleter(), scheduler: StillScheduler(), now: { ShelfFixtures.now },
      calendar: ShelfFixtures.calendar)
    model.hostActions = ShelfViewSnapshotTests.hostActions
    model.opened()
    await model.settle()
    if expanded { model.use(.expand) }
    model.handle(ShelfKeyPress(.right))
    model.handle(ShelfKeyPress(.deleteBackward, modifiers: .command))
    await model.settle()
    #expect(model.undo == ShelfUndo(clipID: 2))
    #expect(model.selection == 3)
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

  @Test func shelf() async {
    let model = await deletedSecondCard(expanded: false)
    assertNotch(model, named: "notch-undo-bar", testName: "shelf")
  }

  @Test func pill() async {
    let model = await deletedSecondCard(expanded: false)
    assertNotch(
      model, named: "pill-undo-bar", testName: "shelf",
      screen: NotchViewSnapshotTests.pillScreen, style: .pill)
  }

  @Test func expanded() async {
    let model = await deletedSecondCard(expanded: true)
    #expect(model.size == .expanded)
    assertNotch(model, named: "notch-undo-bar", testName: "expanded")
  }
}
