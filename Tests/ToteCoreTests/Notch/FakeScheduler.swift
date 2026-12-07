@testable import ToteCore

/// A manual clock: timers fire only when a test calls `advance(by:)`.
@MainActor final class FakeScheduler: NotchScheduler {
  private final class Entry: NotchCancellable {
    let due: Duration
    let fire: @MainActor () -> Void
    var cancelled = false
    init(due: Duration, fire: @escaping @MainActor () -> Void) {
      self.due = due
      self.fire = fire
    }
    func cancel() { cancelled = true }
  }

  private(set) var now: Duration = .zero
  private var entries: [Entry] = []

  /// Timers scheduled and neither fired nor cancelled.
  var pendingCount: Int { entries.count { !$0.cancelled } }

  func schedule(after delay: Duration, _ fire: @escaping @MainActor () -> Void)
    -> any NotchCancellable
  {
    let entry = Entry(due: now + delay, fire: fire)
    entries.append(entry)
    return entry
  }

  func advance(by step: Duration) {
    let end = now + step
    while let next = entries.filter({ !$0.cancelled && $0.due <= end }).min(by: { $0.due < $1.due })
    {
      now = next.due
      entries.removeAll { $0 === next }
      next.fire()
    }
    now = end
    entries.removeAll { $0.cancelled }
  }
}
