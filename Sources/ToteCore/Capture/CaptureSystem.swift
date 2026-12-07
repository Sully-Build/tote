import Foundation

/// The system pasteboard, as capture needs it (AGENTS.md rule 2). Production
/// uses `SystemPasteboard`; tests use a fake, so no test touches the real
/// clipboard.
///
/// Main actor only: with Apple's pasteboard privacy preview on, pasteboard
/// calls off the main thread crashed (RESEARCH.md section 6).
@MainActor public protocol PasteboardSource: AnyObject {
  /// Goes up by one on every write. Reading it never asks for access.
  var changeCount: Int { get }

  /// What macOS allows for reads of this pasteboard's content. Reading it
  /// never asks for access. Before macOS 15.4 it is always `.alwaysAllow`.
  var accessBehavior: PasteboardAccessBehavior { get }

  /// The types of each item on the pasteboard, in item order, without
  /// reading any content. `nil` means the read was denied or not answered;
  /// it never means "empty" (an empty pasteboard is `[]`).
  func itemTypes() -> [[PasteboardType]]?

  /// The data of one type of one item. `nil` means denied, not answered, or
  /// the copying app could not give this type; it never means "empty data".
  func data(forType type: PasteboardType, itemAt index: Int) -> Data?
}

/// An app that a copy came from.
public struct SourceApp: Hashable, Sendable {
  public var bundleID: String
  /// The app's display name, when known. `nil` when the bundle id came from
  /// the `org.nspasteboard.source` marker.
  public var name: String?

  public init(bundleID: String, name: String? = nil) {
    self.bundleID = bundleID
    self.name = name
  }
}

/// Which app is in front (AGENTS.md rule 2). Production uses
/// `SystemFrontmostApp` (NSWorkspace); tests use a fake.
@MainActor public protocol FrontmostAppSource: AnyObject {
  var frontmostApp: SourceApp? { get }
}

/// The clock capture reads (AGENTS.md rule 2).
public protocol CaptureClock: Sendable {
  /// Wall time, stamped on each capture.
  func now() -> Date
  /// Monotonic time, for the read time limit. It does not jump when the user
  /// changes the system clock, so a clock change cannot cut a read short.
  func uptime() -> Duration
}

/// The real clock.
public struct SystemCaptureClock: CaptureClock {
  private let start = ContinuousClock.now

  public init() {}

  public func now() -> Date { Date() }
  public func uptime() -> Duration { ContinuousClock.now - start }
}

/// Something that can be stopped.
@MainActor public protocol CaptureCancellable: AnyObject {
  func cancel()
}

/// A repeating timer on the main run loop (AGENTS.md rule 2). Production uses
/// `MainRunLoopTicker`; tests fire ticks by hand, so no test sleeps.
@MainActor public protocol CaptureTicker: AnyObject {
  func every(_ interval: Duration, _ tick: @escaping @MainActor () -> Void)
    -> any CaptureCancellable
}

/// The real ticker: a `Timer` on the main run loop in the common modes, so it
/// keeps ticking while a menu is open or a window is being resized.
@MainActor public final class MainRunLoopTicker: CaptureTicker {
  private final class Handle: CaptureCancellable {
    var timer: Timer?
    func cancel() {
      timer?.invalidate()
      timer = nil
    }
  }

  public init() {}

  public func every(_ interval: Duration, _ tick: @escaping @MainActor () -> Void)
    -> any CaptureCancellable
  {
    let seconds =
      Double(interval.components.seconds)
      + Double(interval.components.attoseconds) / 1e18
    let timer = Timer(timeInterval: seconds, repeats: true) { _ in
      // The timer is on the main run loop, so it fires on the main thread.
      MainActor.assumeIsolated { tick() }
    }
    // A little slack lets macOS batch wake-ups; 250 ms polls stay well apart.
    timer.tolerance = seconds / 10
    RunLoop.main.add(timer, forMode: .common)
    let handle = Handle()
    handle.timer = timer
    return handle
  }
}
