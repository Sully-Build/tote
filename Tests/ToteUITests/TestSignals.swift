import Foundation
import os

/// A count a test can wait on (AGENTS.md ENV-4: a wait gets a count check,
/// not a wall-clock poll). The same as `CountSignal` in ToteCoreTests (the
/// two test targets cannot share code). No clock: the hang limit is the
/// suite's `.timeLimit`, and a cancelled wait returns at once.
final class UICountSignal: Sendable {
  private struct Waiter {
    let id: UUID
    let target: Int
    let continuation: CheckedContinuation<Void, Never>
  }

  private struct State {
    var count = 0
    var waiters: [Waiter] = []
    var cancelled: Set<UUID> = []
  }

  private let state = OSAllocatedUnfairLock(initialState: State())

  var count: Int { state.withLock { $0.count } }

  func add() {
    let ready = state.withLock { state -> [CheckedContinuation<Void, Never>] in
      state.count += 1
      let count = state.count
      let ready = state.waiters.filter { $0.target <= count }
      state.waiters.removeAll { $0.target <= count }
      return ready.map(\.continuation)
    }
    for continuation in ready { continuation.resume() }
  }

  func wait(until target: Int) async {
    let id = UUID()
    await withTaskCancellationHandler {
      await withCheckedContinuation { continuation in
        let now = state.withLock { state -> Bool in
          if state.count >= target || state.cancelled.contains(id) { return true }
          state.waiters.append(Waiter(id: id, target: target, continuation: continuation))
          return false
        }
        if now { continuation.resume() }
      }
    } onCancel: {
      let waiter = state.withLock { state -> Waiter? in
        state.cancelled.insert(id)
        guard let index = state.waiters.firstIndex(where: { $0.id == id }) else { return nil }
        return state.waiters.remove(at: index)
      }
      waiter?.continuation.resume()
    }
  }
}

/// A time-limit timer that never fires (ENV-5): it waits until its task is
/// cancelled, then throws as `Task.sleep` does. With it, no picture in a
/// UI test can time out on a slow, loaded machine.
let neverFires: @Sendable (Duration) async throws -> Void = { _ in
  let signal = UICountSignal()
  // Nothing adds to it: only the task's cancel ends the wait.
  await signal.wait(until: 1)
  throw CancellationError()
}
