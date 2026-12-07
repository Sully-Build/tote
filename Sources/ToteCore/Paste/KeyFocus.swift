/// Whether one of Tote's windows holds key focus, and word when none does
/// (AGENTS.md rule 2). The notch windows are the real one (ToteUI's
/// `NotchWindowController`); tests use a fake.
///
/// B1: a posted Cmd+V goes to the key window. Sent while the open notch
/// panel was still key, it reached Tote's panel, which has no paste for the
/// card row, so macOS beeped and nothing reached the app in front.
@MainActor public protocol KeyFocusHolder: AnyObject {
  /// True while one of Tote's windows is key: a key posted now would reach
  /// Tote, not the app in front.
  var holdsKeyFocus: Bool { get }
  /// Runs `released` once, the first time Tote is seen to hold no key
  /// focus after this call. Never inside this call, so the caller can
  /// finish its own bookkeeping first. Cancelling stops it.
  func whenKeyFocusReleased(_ released: @escaping @MainActor () -> Void)
    -> any NotchCancellable
}

/// The waiting list behind a real `KeyFocusHolder`. The window side calls
/// `check` after anything that may have moved key focus; the decision of
/// who runs, and that each runs once, is here so it has tests.
@MainActor public final class KeyFocusWaiters {
  private final class Waiter: NotchCancellable {
    var released: (@MainActor () -> Void)?
    init(_ released: @escaping @MainActor () -> Void) { self.released = released }
    func cancel() { released = nil }
  }

  private var waiters: [Waiter] = []

  public init() {}

  /// Waiters neither run nor cancelled.
  public var count: Int { waiters.count { $0.released != nil } }

  public func add(_ released: @escaping @MainActor () -> Void) -> any NotchCancellable {
    let waiter = Waiter(released)
    waiters.append(waiter)
    return waiter
  }

  /// Runs every waiter once when Tote holds no key focus. A waiter added
  /// while they run waits for the next check: it asked after this release.
  public func check(holdsKeyFocus: Bool) {
    guard !holdsKeyFocus, !waiters.isEmpty else { return }
    let ready = waiters
    waiters = []
    for waiter in ready {
      let released = waiter.released
      waiter.released = nil
      released?()
    }
  }
}
