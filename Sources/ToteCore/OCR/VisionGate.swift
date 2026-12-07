import Foundation
import os

/// Lets one Vision read run at a time in the whole helper. Every Vision call
/// goes through `run(_:)`: `VisionTextRecognizer` uses `shared` by default,
/// and text capture (S15) must use it too.
///
/// The failure it prevents: two Vision reads at once while the text model is
/// still loading failed now and then with an `e5rtError` (S14), and the
/// clip was then marked failed for good. The OCR worker reads one image at a
/// time, but text capture can start a read while the worker reads.
///
/// Callers wait in the order they came (first in, first out). A caller
/// cancelled while it waits leaves the queue and throws
/// `CancellationError`; it never runs. The gate is freed only when the body
/// returns or throws, so a cancelled Vision read that is still stopping
/// keeps the next read out until it has stopped.
public final class VisionGate: Sendable {
  /// The one gate the helper's Vision reads share.
  public static let shared = VisionGate()

  private struct Waiter {
    var id: UInt64
    var continuation: CheckedContinuation<Void, any Error>
  }

  private struct State {
    var busy = false
    var nextID: UInt64 = 0
    /// Waiting callers, oldest first. `head` moves forward instead of
    /// removing from the front, so a long queue costs linear time.
    var waiters: [Waiter] = []
    var head = 0
    /// Callers given an id that have not got the gate or left yet.
    var issued: Set<UInt64> = []
    /// Callers cancelled after they got an id but before they joined the
    /// queue.
    var cancelledEarly: Set<UInt64> = []

    mutating func removeWaiter(id: UInt64) -> Waiter? {
      guard let index = waiters[head...].firstIndex(where: { $0.id == id }) else { return nil }
      issued.remove(id)
      return waiters.remove(at: index)
    }

    mutating func popFirst() -> Waiter? {
      guard head < waiters.count else { return nil }
      let first = waiters[head]
      issued.remove(first.id)
      head += 1
      if head == waiters.count {
        waiters.removeAll(keepingCapacity: true)
        head = 0
      }
      return first
    }
  }

  private let state = OSAllocatedUnfairLock(initialState: State())
  /// Test hook: called when a caller finds the gate busy and gets its place
  /// number, before it joins the queue.
  private let didIssue: (@Sendable () -> Void)?
  /// Test hook: called when a caller starts to wait.
  private let didQueue: (@Sendable () -> Void)?

  public init() {
    didIssue = nil
    didQueue = nil
  }

  init(didQueue: @escaping @Sendable () -> Void) {
    didIssue = nil
    self.didQueue = didQueue
  }

  init(didIssue: @escaping @Sendable () -> Void, didQueue: @escaping @Sendable () -> Void) {
    self.didIssue = didIssue
    self.didQueue = didQueue
  }

  /// Runs `body` when no other body of this gate runs.
  ///
  /// Never call `run` from inside a body of the same gate: the inner call
  /// waits for the outer body to end, and the outer body waits for the inner
  /// call, forever.
  public func run<T>(_ body: () async throws -> T) async throws -> T {
    try await acquire()
    defer { release() }
    return try await body()
  }

  private func acquire() async throws {
    try Task.checkCancellation()
    let id: UInt64? = state.withLock { state in
      guard state.busy else {
        state.busy = true
        return nil
      }
      state.nextID += 1
      state.issued.insert(state.nextID)
      return state.nextID
    }
    guard let id else { return }
    didIssue?()

    try await withTaskCancellationHandler {
      try await withCheckedThrowingContinuation { continuation in
        let cancelled = state.withLock { state in
          if state.cancelledEarly.remove(id) != nil {
            state.issued.remove(id)
            return true
          }
          state.waiters.append(Waiter(id: id, continuation: continuation))
          return false
        }
        if cancelled {
          continuation.resume(throwing: CancellationError())
        } else {
          didQueue?()
        }
      }
    } onCancel: {
      let waiter = state.withLock { state -> Waiter? in
        if let waiter = state.removeWaiter(id: id) { return waiter }
        // Not queued yet: the continuation sees this and throws at once.
        // Already handed the gate (no longer issued): nothing to undo; the
        // body sees the cancellation and the gate is freed when it ends.
        if state.issued.contains(id) { state.cancelledEarly.insert(id) }
        return nil
      }
      waiter?.continuation.resume(throwing: CancellationError())
    }
  }

  /// Hands the gate to the oldest waiter, or frees it.
  private func release() {
    let next = state.withLock { state in
      let next = state.popFirst()
      if next == nil { state.busy = false }
      return next
    }
    next?.continuation.resume()
  }
}
