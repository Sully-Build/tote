import Foundation
import Testing

@testable import ToteCore

/// Deleting one clip in the live helper (R6): the host gets the new count
/// through status (no event of its own), the shelf deletes through the
/// store, and the clip's exports go when its undo window ends, when the
/// helper exits, or, after a crash, at the next launch. The window runs on
/// the shelf's fake clock (`shelfClock`, ENV-8), never on real time.
extension HelperAssemblyTests {
  /// Two clips copied, the shelf open on them, newest first.
  private func twoClipsInTheShelf() async throws -> ShelfModel {
    _ = assembly.session.start()
    try set(.defaults)
    copy("one")
    rig.storeClock.advance(seconds: 1)
    copy("two")
    let shelf = await openShelf()
    #expect(shelf.cards.map(\.title) == ["two", "one"])
    return shelf
  }

  @Test func aDeleteInTheShelfSendsTheNewCountAndUndoSendsItBack() async throws {
    let shelf = try await twoClipsInTheShelf()
    sink.sent = []

    shelf.handle(ShelfKeyPress(.deleteBackward, modifiers: .command))
    await shelf.settle()
    // The undo window runs on the shelf's clock, which only the test moves
    // (ENV-8): however slow this run, Undo below is inside the window.
    #expect(shelfClock.pendingCount == 1)

    #expect(try rig.storedTexts() == ["one"])
    #expect(sink.statuses.last?.clipCount == 1)
    #expect(shelf.cards.map(\.title) == ["one"])
    // Status only: no event names the deleted clip.
    #expect(sink.sent.allSatisfy { if case .status = $0 { true } else { false } })

    shelf.handle(ShelfKeyPress(.character("z"), modifiers: .command))
    await shelf.settle()

    #expect(try rig.storedTexts() == ["two", "one"])
    #expect(sink.statuses.last?.clipCount == 2)
    #expect(shelf.cards.map(\.title) == ["two", "one"])
  }

  @Test func theUndoWindowsEndRemovesTheClipsExports() async throws {
    let shelf = try await twoClipsInTheShelf()
    let id = try #require(shelf.selection)
    _ = try folder.write(Data([1]), named: "clip-\(id).png")

    shelf.delete(id)
    await shelf.settle()
    #expect(folder.files.keys.contains("clip-\(id).png"))

    // The production window, moved by hand: just before it ends the
    // export is still there and Undo still offered; at 5 s both go.
    #expect(ShelfModel.undoWindow == .seconds(5))
    shelfClock.advance(by: ShelfModel.undoWindow - .milliseconds(1))
    await shelf.settle()
    #expect(folder.files.keys.contains("clip-\(id).png"))
    #expect(shelf.undo != nil)

    shelfClock.advance(by: .milliseconds(1))
    await shelf.settle()
    #expect(shelf.undo == nil)
    #expect(folder.files.isEmpty)
  }

  /// The helper exits inside the window: the delete is final, and its
  /// files go before the exit.
  @Test func shutdownEndsAPendingDelete() async throws {
    let shelf = try await twoClipsInTheShelf()
    let id = try #require(shelf.selection)
    _ = try folder.write(Data([1]), named: "clip-\(id).png")
    shelf.delete(id)
    await shelf.settle()

    assembly.shutdown()

    #expect(shelf.undo == nil)
    #expect(folder.files.isEmpty)
    #expect(try rig.store.clip(id: id) == nil)
  }

  @Test func clearHistoryEndsAPendingDelete() async throws {
    let shelf = try await twoClipsInTheShelf()
    shelf.delete(try #require(shelf.selection))
    await shelf.settle()
    #expect(shelf.undo != nil)

    try clearHistory()
    await shelf.settle()

    #expect(shelf.undo == nil)
    shelf.undoDelete()
    await shelf.settle()
    #expect(try rig.storedTexts().isEmpty)
  }

  /// The one-time wipe of an older history (a VACUUM, seconds on a large
  /// file) never runs before hello: not when the store opens, not when the
  /// helper is put together, only as a worker job after `start()` (review
  /// round 1: the host stops a helper with no hello after 10 s).
  @Test func theOneTimeWipeRunsOnTheWorkerAfterStart() throws {
    let worker = HeldWorker()
    let rig = try PipelineRig.inMemory(worker: worker)
    let wiped = { try rig.store.setting(Bool.self, forKey: ClipStore.freedPagesWipedKey) }
    let assembly = Self.assemble(
      store: rig.store, pipeline: rig.pipeline, paste: paste, folder: folder,
      registrar: FakeHotkeyRegistrar(), logs: logs, later: later, toolBox: ToolBox())
    worker.runAll()
    #expect(try wiped() == nil)

    _ = assembly.session.start()
    assembly.start()

    #expect(worker.count == 1)
    #expect(try wiped() == nil)
    worker.runAll()
    #expect(try wiped() == true)
  }

  /// A crash inside an undo window left an export of a clip that is gone.
  @Test func launchRemovesExportsOfClipsThatAreGone() throws {
    let kept = try rig.store.insert(StoreFixtures.text("kept")).clip.id
    _ = try folder.write(Data([1]), named: "clip-\(kept).png")
    _ = try folder.write(Data([2]), named: "clip-\(kept + 50).png")

    _ = Self.assemble(
      store: rig.store, pipeline: rig.pipeline, paste: paste, folder: folder,
      registrar: FakeHotkeyRegistrar(), logs: logs, later: later, toolBox: ToolBox())

    #expect(Array(folder.files.keys) == ["clip-\(kept).png"])
  }
}
