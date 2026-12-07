import Foundation

/// Watches the pasteboard and hands every new copy, read whole, to a sink.
///
/// macOS has no "pasteboard changed" event, so the watcher polls
/// `changeCount` (DESIGN.md section 4). Everything runs on the main actor:
/// with Apple's pasteboard privacy preview on, reads off the main thread
/// crashed (RESEARCH.md section 6).
@MainActor public final class ClipboardWatcher {
  /// Copies with any of these types are never read or stored (AGENTS.md
  /// rule 6): `PasteboardType.neverStored`. Fixed, not configurable:
  /// settings that replace the user's skipped types must not be able to
  /// turn this off.
  public static let neverStoredTypes = PasteboardType.neverStored

  public struct Configuration: Sendable {
    public var pollInterval: Duration = .milliseconds(250)
    public var readTimeLimit: Duration = .seconds(2)
    /// Extra types to skip (user rules, password-manager types), on top of
    /// `neverStoredTypes`. Checked before any content is read.
    public var skippedTypes: Set<PasteboardType> = []
    /// The user paused capture. A change seen while paused is marked handled
    /// and skipped with no pasteboard call at all, so its content never
    /// enters memory. Resuming (setting it back to `false` on the watcher's
    /// `configuration`) first marks a change made since the last poll as
    /// handled the same way, so the next poll does not read a copy made
    /// while paused.
    public var paused = false

    public init() {}
  }

  private let pasteboard: any PasteboardSource
  private let frontmost: any FrontmostAppSource
  private let clock: any CaptureClock
  private let ticker: any CaptureTicker
  private let sink: any CaptureSink
  public var configuration: Configuration {
    didSet {
      if oldValue.paused, !configuration.paused { skipChangeMadeWhilePaused() }
    }
  }
  /// The last `changeCount` handled. Starts at the count seen when the
  /// watcher is made, so whatever was on the pasteboard before Tote ran is
  /// not recorded as a new copy.
  private var lastChangeCount: Int
  private var timer: (any CaptureCancellable)?
  /// Changes not read because access was not allowed. See
  /// `PasteboardAccessStatus.copiesNotSaved`.
  private var copiesNotSaved = 0

  public init(
    pasteboard: any PasteboardSource,
    frontmost: any FrontmostAppSource,
    clock: any CaptureClock,
    ticker: any CaptureTicker,
    sink: any CaptureSink,
    configuration: Configuration = Configuration()
  ) {
    self.pasteboard = pasteboard
    self.frontmost = frontmost
    self.clock = clock
    self.ticker = ticker
    self.sink = sink
    self.configuration = configuration
    self.lastChangeCount = pasteboard.changeCount
  }

  /// Starts polling on the main run loop. Copies made before this call are
  /// not captured, also after a `stop()`.
  public func start() {
    guard timer == nil else { return }
    lastChangeCount = pasteboard.changeCount
    timer = ticker.every(configuration.pollInterval) { [weak self] in self?.poll() }
  }

  /// The access state now, and the copies not saved because of it. Reads
  /// `accessBehavior` again (it never asks for access), so a choice the user
  /// makes in System Settings shows without waiting for the next copy.
  public func accessStatus() -> PasteboardAccessStatus {
    PasteboardAccessStatus(
      access: PasteboardAccess(pasteboard.accessBehavior), copiesNotSaved: copiesNotSaved)
  }

  /// The "request access" intent: call it only on a user click (the host's
  /// onboarding button), never on a timer. macOS has no API to ask for
  /// pasteboard access, and an app is listed in System Settings > Privacy &
  /// Security > Paste from Other Apps only after a read has shown the alert.
  /// So, when the app is not listed yet (`.default`), this reads one type of
  /// the copy on the pasteboard and throws the data away; it is not a
  /// capture.
  ///
  /// The read blocks the main thread until the user answers the alert (about
  /// 60 s at most, RESEARCH.md section 6). The type list is read first and
  /// never asks; a copy that capture would skip unread is left unread here
  /// too (AGENTS.md rule 6).
  public func requestAccess() -> PasteboardAccessRequestResult {
    guard pasteboard.accessBehavior == .default else { return .alreadyListed }
    guard let types = pasteboard.itemTypes(),
      let first = types.first?.first,
      skipReason(forTypes: types.flatMap(\.self)) == nil
    else { return .nothingToRead }
    _ = pasteboard.data(forType: first, itemAt: 0)
    return .asked
  }

  public func stop() {
    timer?.cancel()
    timer = nil
  }

  /// Checks the pasteboard once. Reads content only when `changeCount` has
  /// moved, and handles each change exactly once: a change that could not be
  /// read is not tried again, because a denied or unanswered read would block
  /// the main thread again on every poll.
  @discardableResult public func poll() -> CaptureOutcome {
    let count = pasteboard.changeCount
    guard count != lastChangeCount else { return .unchanged }
    lastChangeCount = count
    let outcome = configuration.paused ? .skipped(.paused) : readIfAllowed(changeCount: count)
    switch outcome {
    case .captured(let copy): sink.didCapture(copy)
    case .skipped(let reason): sink.didSkip(reason, changeCount: count)
    case .unchanged: break
    }
    return outcome
  }

  /// On resume: a change made after the last poll was made while paused.
  /// It is marked handled and reported as `.paused` using `changeCount`
  /// only (which never reads content or asks for access), so a resume that
  /// lands before the next poll cannot let that poll read it.
  private func skipChangeMadeWhilePaused() {
    let count = pasteboard.changeCount
    guard count != lastChangeCount else { return }
    lastChangeCount = count
    sink.didSkip(.paused, changeCount: count)
  }

  /// Pasteboard privacy (RESEARCH.md section 6) is checked before any other
  /// call, the type list included: once Apple enforces it, a background read
  /// shows an alert (whose Allow lasts one copy) or blocks the main thread
  /// for about 60 s, on every copy the user makes. `accessBehavior` itself
  /// never asks.
  private func readIfAllowed(changeCount count: Int) -> CaptureOutcome {
    let access = PasteboardAccess(pasteboard.accessBehavior)
    guard access == .allowed else {
      copiesNotSaved += 1
      return .skipped(.accessNotAllowed(access))
    }
    return read(changeCount: count)
  }

  private func read(changeCount count: Int) -> CaptureOutcome {
    let started = clock.uptime()
    // Taken before the reads, which can be slow, so it is the app in front
    // when the change was seen.
    let front = frontmost.frontmostApp
    guard let types = pasteboard.itemTypes() else { return .skipped(.unreadable) }
    let allTypes = types.flatMap(\.self)
    if allTypes.isEmpty { return .skipped(.empty) }
    // Decide on the type list alone, before any content is read: a skipped
    // copy's content must never reach Tote's memory (AGENTS.md rule 6), and
    // reading it could make the copying app render it for nothing.
    if let reason = skipReason(forTypes: allTypes) { return .skipped(reason) }

    var items: [CapturedCopy.Item] = []
    for (index, itemTypes) in types.enumerated() {
      var item = CapturedCopy.Item(representations: [])
      for type in itemTypes {
        // A pasteboard read cannot be cut short on the main thread (an
        // unanswered read blocks about 60 s), so the limit is checked before
        // each read: one slow read can pass it, but no read starts after it.
        // The whole copy is dropped, so a half-read copy is never stored.
        if clock.uptime() - started >= configuration.readTimeLimit {
          return .skipped(.readTimedOut)
        }
        if let data = pasteboard.data(forType: type, itemAt: index) {
          item.representations.append(.init(type: type, data: data))
        } else {
          item.missingTypes.append(type)
        }
      }
      if !item.representations.isEmpty { items.append(item) }
    }
    // Reading changeCount again is cheap and never asks for access. Without
    // it, a copy made mid-read would give types of two copies in one clip.
    if pasteboard.changeCount != count { return .skipped(.changedWhileReading) }
    // `nil` for every type is access denied or no answer, not an empty copy.
    if items.isEmpty { return .skipped(.unreadable) }
    return .captured(
      CapturedCopy(
        changeCount: count, capturedAt: clock.now(), sourceApp: sourceApp(of: items) ?? front,
        items: items))
  }

  private func skipReason(forTypes types: [PasteboardType]) -> CaptureSkipReason? {
    if types.contains(.toteOwnWrite) { return .ownWrite }
    if let type = types.first(where: Self.neverStoredTypes.contains) {
      return .skippedType(type)
    }
    if let type = types.first(where: configuration.skippedTypes.contains) {
      return .skippedType(type)
    }
    return nil
  }

  /// The copying app's own `org.nspasteboard.source` marker, if set. It is
  /// exact; the app in front, the fallback, is a guess (the copy may have been made by a background app, or
  /// up to one poll interval before the user switched apps).
  private func sourceApp(of items: [CapturedCopy.Item]) -> SourceApp? {
    for item in items {
      guard let data = item.data(for: .source),
        let marker = String(data: data, encoding: .utf8)?
          .trimmingCharacters(in: .whitespacesAndNewlines),
        !marker.isEmpty
      else { continue }
      return SourceApp(bundleID: marker)
    }
    return nil
  }
}
