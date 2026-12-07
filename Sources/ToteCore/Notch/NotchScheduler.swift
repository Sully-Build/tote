/// A pending timer that can be stopped.
@MainActor public protocol NotchCancellable: AnyObject {
  func cancel()
}

/// The clock behind the hover and leave delays (AGENTS.md rule 2: the clock
/// goes behind a protocol). Tests use a manual clock, so no test sleeps.
@MainActor public protocol NotchScheduler: AnyObject {
  /// Runs `fire` on the main actor after `delay`, unless cancelled first.
  func schedule(after delay: Duration, _ fire: @escaping @MainActor () -> Void)
    -> any NotchCancellable
}

/// The real clock: one main-actor task per timer.
@MainActor public final class TaskNotchScheduler: NotchScheduler {
  private final class Handle: NotchCancellable {
    var task: Task<Void, Never>?
    func cancel() { task?.cancel() }
  }

  public init() {}

  public func schedule(after delay: Duration, _ fire: @escaping @MainActor () -> Void)
    -> any NotchCancellable
  {
    let handle = Handle()
    handle.task = Task { @MainActor in
      try? await Task.sleep(for: delay)
      // A cancel that lands after the sleep ends but before this task runs
      // again is still seen here, because both run on the main actor.
      guard !Task.isCancelled else { return }
      fire()
    }
    return handle
  }
}
