import Foundation

/// What happened to one pasteboard change or one sweep. Holds ids, types,
/// sizes and pattern names, never content (AGENTS.md rule 7), so the helper
/// may log it and tests can assert on it.
public enum PipelineEvent: Equatable, Sendable {
  case stored(Clip.ID, isNew: Bool)
  /// The watcher skipped the change (pause, own write, a skipped type, no
  /// access, ...). For most reasons nothing was read.
  case skippedByCapture(CaptureSkipReason)
  /// The copy was read, then the rules (S4) refused it: ignored app, size,
  /// or a pattern check. It was not stored.
  case skippedByRules(CopySkipReason)
  case swept(deleted: Int)
  /// Clear history deleted this many clips (audit finding 1).
  case cleared(deleted: Int)
  case failed(PipelineFailure)
}

/// A store step that threw. No error text: GRDB and file errors can name
/// paths, and the helper must not pass on more than it needs.
public enum PipelineFailure: Equatable, Sendable {
  case store
  case sweep
  /// Clear history could not delete the clips.
  case clear
  /// A screenshot file could not be read (the user denied folder access,
  /// the file is gone or empty). Never the file name: users name
  /// screenshots after what they show.
  case screenshotRead
}

/// The helper's clipboard history, end to end: capture (S3) → rules (S4) →
/// type detection (S5) → store (S2), driven by the host's settings. A new
/// image clip then gets OCR in the background (S14, W2). When the host turns
/// screenshot history on, new screenshot files take the same rules → store
/// → OCR path (W2, `CapturePipeline+Screenshots.swift`).
///
/// The helper's `main.swift` only builds the real adapters and hands them
/// in; every decision about when to read, what to keep and when to sweep is
/// here, so it is tested with fakes (AGENTS.md rules 1 and 2).
///
/// Nothing is read until the host's first settings arrive (`apply(_:)`):
/// the host may have saved `paused: true`, and a copy taken with the
/// defaults in that moment would break the user's pause. The retention
/// sweep waits for them too, because sweeping with the 30-day default
/// would delete clips that a host set to 90 days still keeps.
@MainActor public final class CapturePipeline {
  /// How often the retention sweep runs after the first one.
  public static let sweepInterval: Duration = .seconds(3600)

  /// Every change outcome and every sweep, for logs and tests.
  public var onEvent: (@MainActor (PipelineEvent) -> Void)?
  /// The clip count may have changed: the helper sends a fresh status now,
  /// rather than at its next 2 s refresh.
  public var onChange: (@MainActor () -> Void)?
  /// `true` once the host's first settings arrived and the watcher runs.
  public private(set) var isCapturing = false
  /// The clips in the store, as of the last insert, sweep or launch count.
  /// Kept here so building a status never reads the database on the main
  /// thread.
  public private(set) var clipCount = 0

  let store: ClipStore
  let worker: any PipelineWorker
  /// Stamps drops (R2a); the watcher stamps copies with the same clock.
  let captureClock: any CaptureClock
  let sweepTicker: any CaptureTicker
  private let ocr: (any OCRQueue)?
  private let watcher: ClipboardWatcher
  /// `nil`: this helper has no screenshot history.
  let screenshotSources: ScreenshotSources?
  /// Runs only while screenshot history is on.
  var screenshotWatcher: ScreenshotWatcher?
  var screenshotCheck: (any CaptureCancellable)?
  var screenshotSession: ScreenshotSession?
  /// When the folder is read for access and when the watcher runs (R11).
  var screenshotGate = ScreenshotAccessGate()
  /// A screenshot folder lookup runs on the access worker.
  var screenshotLookupRunning = false
  /// Settings came while a lookup ran: one more lookup follows it.
  var screenshotSettingsLookupWanted = false
  /// `nil` until the host's first settings.
  private(set) var rules: CaptureRules?
  private var retention: Retention?
  private var sweepTimer: (any CaptureCancellable)?

  public init(
    pasteboard: any PasteboardSource,
    frontmost: any FrontmostAppSource,
    clock: any CaptureClock,
    ticker: any CaptureTicker,
    store: ClipStore,
    worker: any PipelineWorker,
    sweepTicker: any CaptureTicker,
    ocr: (any OCRQueue)? = nil,
    screenshots: ScreenshotSources? = nil
  ) {
    let relay = SinkRelay()
    self.watcher = ClipboardWatcher(
      pasteboard: pasteboard, frontmost: frontmost, clock: clock, ticker: ticker, sink: relay)
    self.store = store
    self.worker = worker
    self.captureClock = clock
    self.sweepTicker = sweepTicker
    self.ocr = ocr
    self.screenshotSources = screenshots
    relay.pipeline = self
    // Counting reads the database, so it runs on the worker too.
    worker.run(
      { try? store.clipCount() }, then: { [weak self] count in self?.update(count: count) })
    // Images that wait for OCR from before this launch (a restart, a crash,
    // or images stored before OCR existed). OCR is not capture, so it does
    // not wait for the host's settings.
    ocr?.scheduleDrain()
  }

  /// Applies the host's settings. Call it on every accepted `settings.set`
  /// (`HelperSession.onSettingsReceived`), also when nothing changed: the
  /// first call is what starts capture. Settings `SettingsCheck` refuses are
  /// ignored here; the session has already answered the host with an error.
  public func apply(_ settings: ToteProtocol.Settings) {
    guard let newRules = try? CaptureRules(settings: settings) else { return }
    rules = newRules
    watcher.configuration.paused = newRules.paused
    // Checked by the watcher before any content is read, so a skipped copy
    // never enters memory (S3, S4). The three nspasteboard.org markers stay
    // in the watcher's own fixed list.
    watcher.configuration.skippedTypes = Set(newRules.extraSkippedTypes.map { PasteboardType($0) })
    let newRetention = Retention(settings.retention)
    let retentionChanged = newRetention != retention
    retention = newRetention
    if !isCapturing {
      isCapturing = true
      watcher.start()
      sweepTimer = sweepTicker.every(Self.sweepInterval) { [weak self] in self?.sweep() }
    }
    // The first settings, or a new retention: sweep at once, so a shorter
    // retention takes effect now and not up to an hour later.
    if retentionChanged { sweep() }
    // Absent means on, the default (questions.md Q10, R11).
    setScreenshotHistory(on: settings.screenshotHistory != false)
  }

  /// The status the helper reports, with the permissions it read itself.
  public func status(permissions: ToteProtocol.Permissions) -> ToteProtocol.Status {
    ToteProtocol.Status(
      clipCount: clipCount, permissions: permissions,
      pasteboardAccess: ToteProtocol.PasteboardAccess(watcher.accessStatus()),
      screenshotAccess: screenshotAccessStatus)
  }

  /// Answers the host's `pasteboard.requestAccess` (S17). See
  /// `ClipboardWatcher.requestAccess()`: it may block the main thread while
  /// the macOS alert is open.
  public func answer(
    _ request: ToteProtocol.PasteboardRequestAccessMessage
  ) -> ToteProtocol.HelperMessage {
    watcher.answer(request)
  }

  // MARK: work

  fileprivate func handle(_ copy: CapturedCopy) {
    // The watcher runs only after the first settings, so rules are set.
    guard let rules else { return }
    let store = self.store
    worker.run(
      { Self.process(copy, rules: rules, store: store) },
      then: { [weak self] outcome in self?.finish(outcome) })
  }

  func report(_ event: PipelineEvent) {
    onEvent?(event)
  }

  private func sweep() {
    guard let retention else { return }
    let store = self.store
    worker.run(
      { () -> Outcome in
        do {
          let deleted = try store.sweep(retention: retention)
          return Outcome(event: .swept(deleted: deleted), count: try? store.clipCount())
        } catch {
          return Outcome(event: .failed(.sweep), count: nil)
        }
      },
      then: { [weak self] outcome in self?.finish(outcome) })
  }

  /// Clear history (DESIGN.md decision 24): `ClipStore.clearHistory()` on
  /// the worker, so it runs after any copy still being stored and never
  /// blocks the main thread. `also` runs on the worker after it (the helper
  /// empties its exports and the damaged copy there). `done` gets the
  /// number deleted, or `nil` when the delete failed, before the new count
  /// goes out, so the host has its answer before the status.
  public func clearHistory(
    also: @escaping @Sendable () -> Void = {}, then done: @escaping @MainActor (Int?) -> Void
  ) {
    let store = self.store
    worker.run(
      { () -> Outcome in
        defer { also() }
        do {
          let deleted = try store.clearHistory()
          return Outcome(event: .cleared(deleted: deleted), count: try? store.clipCount())
        } catch {
          return Outcome(event: .failed(.clear), count: nil)
        }
      },
      then: { [weak self] outcome in
        if case .cleared(let deleted) = outcome.event { done(deleted) } else { done(nil) }
        self?.finish(outcome)
      })
  }

  /// The history changed outside capture: the user deleted a clip in the
  /// shelf or put one back (R6). Counts again on the worker and sends the
  /// new count (`onChange`). A clip put back may be an image that still
  /// waits for OCR, so the OCR queue is woken too (cheap when idle).
  public func recount() {
    let store = self.store
    worker.run(
      { try? store.clipCount() },
      then: { [weak self] count in
        self?.update(count: count)
        self?.ocr?.scheduleDrain()
      })
  }

  /// The one-time wipe of a history written before secure delete
  /// (`ClipStore.wipeFreedPagesIfNeeded()`), on the worker: after any copy
  /// already queued, before the next one, and never on the main thread.
  /// The helper calls it after `hello`, at every launch (R6 review round 1).
  /// It also finishes an index `optimize` that a helper exit cut off
  /// (review round 2).
  public func wipeFreedPages() {
    let store = self.store
    worker.run({ store.wipeFreedPagesIfNeeded() }, then: { _ in })
  }

  func finish(_ outcome: Outcome) {
    update(count: outcome.count)
    if outcome.imageAwaitsOCR { ocr?.scheduleDrain() }
    onEvent?(outcome.event)
  }

  private func update(count: Int?) {
    guard let count else { return }
    clipCount = count
    onChange?()
  }

  struct Outcome: Sendable {
    var event: PipelineEvent
    var count: Int?
    /// A clip was stored that waits for OCR (a new image).
    var imageAwaitsOCR = false
  }

  /// Rules, then detection, then the store, for one copy. Runs on the
  /// worker. The plain text is decoded once and given to both the pattern
  /// checks and detection (S4 and S5 adapters).
  nonisolated static func process(
    _ copy: CapturedCopy, rules: CaptureRules, store: ClipStore
  ) -> Outcome {
    let plainText = PasteboardType("public.utf8-plain-text")
    let texts = copy.items.compactMap { item in
      item.data(for: plainText).flatMap { String(data: $0, encoding: .utf8) }
    }
    let types = copy.items.flatMap { $0.representations.map(\.type.rawValue) }
    let candidate = CopyCandidate(
      types: types + copy.items.flatMap { $0.missingTypes.map(\.rawValue) },
      sourceAppBundleID: copy.sourceApp?.bundleID,
      byteCount: copy.items.reduce(0) { sum, item in
        item.representations.reduce(sum) { $0 + $1.data.count }
      },
      texts: texts)
    if case .skip(let reason) = CaptureFilter.decide(candidate, rules: rules) {
      return Outcome(event: .skippedByRules(reason), count: nil)
    }
    let detection = ContentDetector.detect(DetectionInput(types: types, text: texts.first))
    let clip = NewClip(
      items: copy.items.map { item in
        item.representations.map { PasteboardRepresentation(type: $0.type, data: $0.data) }
      },
      kind: ClipKind(detection.kind), text: texts.first, sourceApp: copy.sourceApp?.bundleID,
      sourceAppName: copy.sourceApp?.name, tags: detection.tags)
    return insert(clip, into: store)
  }

  /// Stores a clip that passed the rules. Runs on the worker.
  nonisolated static func insert(_ clip: NewClip, into store: ClipStore) -> Outcome {
    do {
      let result = try store.insert(clip)
      return Outcome(
        event: .stored(result.clip.id, isNew: result.isNew), count: try? store.clipCount(),
        imageAwaitsOCR: result.clip.ocrState == .pending)
    } catch {
      return Outcome(event: .failed(.store), count: nil)
    }
  }
}

/// The watcher holds its sink strongly and the pipeline holds the watcher,
/// so the sink points back to the pipeline weakly to avoid a cycle.
@MainActor private final class SinkRelay: CaptureSink {
  weak var pipeline: CapturePipeline?

  func didCapture(_ copy: CapturedCopy) { pipeline?.handle(copy) }

  func didSkip(_ reason: CaptureSkipReason, changeCount: Int) {
    pipeline?.report(.skippedByCapture(reason))
  }
}

extension Retention {
  /// The host's retention setting. Same cases as the wire enum.
  public init(_ retention: ToteProtocol.Retention) {
    switch retention {
    case .days7: self = .days7
    case .days15: self = .days15
    case .days30: self = .days30
    case .days90: self = .days90
    case .forever: self = .forever
    }
  }
}

extension ClipKind {
  /// The kind type detection picked. Same cases as `DetectedKind`.
  public init(_ kind: DetectedKind) {
    switch kind {
    case .text: self = .text
    case .link: self = .link
    case .image: self = .image
    case .file: self = .file
    case .color: self = .color
    case .code: self = .code
    case .json: self = .json
    }
  }
}
