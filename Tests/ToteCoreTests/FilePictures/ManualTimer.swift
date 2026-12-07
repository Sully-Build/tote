import Foundation
import os

/// A count a test can wait on (AGENTS.md ENV-4: a wait gets a count check,
/// not a wall-clock poll). `wait(until:)` resumes as soon as the count
/// reaches the target, however loaded the machine is. There is no clock
/// here: the hang limit is the suite's `.timeLimit`, and a wait whose task
/// is cancelled (by that limit) returns at once, so a test that would hang
/// fails instead.
final class CountSignal: Sendable {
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

/// The time limit's timer, driven by hand (ENV-5). A sleep waits until the
/// test calls `fire()` or its task is cancelled (then it throws, as
/// `Task.sleep` does). Never fired, it is a limit that never runs out, so a
/// test's result cannot depend on how fast a loaded machine is.
final class ManualTimer: Sendable {
  private struct State {
    var limits: [Duration] = []
    var sleeping: [UUID: CheckedContinuation<Bool, Never>] = [:]
    var cancelled: Set<UUID> = []
  }

  private let state = OSAllocatedUnfairLock(initialState: State())
  /// Counts sleeps that have started, so a test fires only once the timer
  /// is waiting.
  let started = CountSignal()

  /// The limits asked for, in order.
  var limits: [Duration] { state.withLock { $0.limits } }

  var sleep: @Sendable (Duration) async throws -> Void {
    { [self] limit in try await self.wait(limit) }
  }

  /// Ends every sleep now waiting.
  func fire() {
    let sleeping = state.withLock { state in
      defer { state.sleeping.removeAll() }
      return Array(state.sleeping.values)
    }
    for continuation in sleeping { continuation.resume(returning: true) }
  }

  private func wait(_ limit: Duration) async throws {
    let id = UUID()
    let fired = await withTaskCancellationHandler {
      await withCheckedContinuation { continuation in
        let cancelled = state.withLock { state -> Bool in
          state.limits.append(limit)
          if state.cancelled.contains(id) { return true }
          state.sleeping[id] = continuation
          return false
        }
        if cancelled {
          continuation.resume(returning: false)
        } else {
          started.add()
        }
      }
    } onCancel: {
      let continuation = state.withLock { state in
        state.cancelled.insert(id)
        return state.sleeping.removeValue(forKey: id)
      }
      continuation?.resume(returning: false)
    }
    if !fired { throw CancellationError() }
  }
}
