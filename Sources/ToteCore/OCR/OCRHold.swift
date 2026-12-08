import Foundation
import os

/// Holds background OCR while the notch is open (R14c rule A, user
/// decision FINAL).
///
/// With the expanded view open, OCR of text-heavy screenshots peaked at
/// about 308 MB (R14c benchmark), over the 250 MB cap: the view and Vision
/// together. While the notch is open the OCR worker starts no read; a read
/// already under way finishes and is stored. When the notch closes, the
/// worker goes on. Text capture (a user's own request) does not go through
/// the worker and is never held.
///
/// The shelf opens and closes it (`ShelfModel.opened()` / `closed()`); it
/// starts closed, as the helper does.
public final class OCRHold: Sendable {
  private struct State {
    var open = false
    var waiters: [UUID: CheckedContinuation<Void, Never>] = [:]
    /// Waits cancelled before their continuation was stored.
    var cancelled: Set<UUID> = []
  }

  private let state = OSAllocatedUnfairLock(initialState: State())
  /// Test hook: a caller started to wait for the close.
  private let didWait: (@Sendable () -> Void)?

  public init() {
    didWait = nil
  }

  init(didWait: @escaping @Sendable () -> Void) {
    self.didWait = didWait
  }

  public var isOpen: Bool { state.withLock { $0.open } }

  public func notchOpened() {
    state.withLock { $0.open = true }
  }

  public func notchClosed() {
    let waiting = state.withLock { state -> [CheckedContinuation<Void, Never>] in
      state.open = false
      defer { state.waiters.removeAll() }
      return Array(state.waiters.values)
    }
    for continuation in waiting { continuation.resume() }
  }

  /// Returns at once while the notch is closed, else when it closes.
  /// Throws `CancellationError` when the task is cancelled while it waits.
  func untilClosed() async throws {
    let id = UUID()
    await withTaskCancellationHandler {
      await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
        let now = state.withLock { state -> Bool in
          if !state.open || state.cancelled.remove(id) != nil { return true }
          state.waiters[id] = continuation
          return false
        }
        if now { continuation.resume() } else { didWait?() }
      }
    } onCancel: {
      let waiting = state.withLock { state -> CheckedContinuation<Void, Never>? in
        guard let continuation = state.waiters.removeValue(forKey: id) else {
          state.cancelled.insert(id)
          return nil
        }
        return continuation
      }
      waiting?.resume()
    }
    state.withLock { _ = $0.cancelled.remove(id) }
    try Task.checkCancellation()
  }
}
