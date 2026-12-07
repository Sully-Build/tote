import Foundation
import os

/// Asks for an OCR drain without waiting for it (AGENTS.md rule 2: the
/// background task is a seam). Production uses `BackgroundOCR`; pipeline
/// tests count the calls.
public protocol OCRQueue: Sendable {
  /// Starts reading every image clip that waits for OCR, in the background.
  /// Returns at once. Cheap when a drain already runs: that drain also
  /// reads the new clip.
  func scheduleDrain()
}

/// Runs `OCRWorker.drain()` in a detached task at utility priority, so a
/// call from the main actor never waits on Vision and the read never runs on
/// the main thread (a full-screen screenshot takes a second or more).
public final class BackgroundOCR: OCRQueue {
  private struct Running {
    var nextID: UInt64 = 0
    var tasks: [UInt64: Task<Void, Never>] = [:]
    /// Drains that ended before their task was recorded.
    var endedEarly: Set<UInt64> = []
  }

  private let worker: OCRWorker
  /// Drains that have not ended. Each removes itself when it ends, so the
  /// list stays short however many images the helper reads.
  private let running = OSAllocatedUnfairLock(initialState: Running())

  public init(worker: OCRWorker) { self.worker = worker }

  public func scheduleDrain() {
    let worker = worker
    let running = running
    let id = running.withLock { state in
      state.nextID += 1
      return state.nextID
    }
    let task = Task.detached(priority: .utility) {
      _ = await worker.drain()
      running.withLock { state in
        if state.tasks.removeValue(forKey: id) == nil { state.endedEarly.insert(id) }
      }
    }
    running.withLock { state in
      if state.endedEarly.remove(id) == nil { state.tasks[id] = task }
    }
  }

  /// Waits until no drain runs. For tests: production never waits.
  func waitUntilIdle() async {
    while let task = running.withLock({ $0.tasks.values.first }) {
      await task.value
    }
  }
}
