import Foundation
import UniformTypeIdentifiers
import os

/// Screenshot history (DESIGN.md section 2; S14's watcher, wired in W2).
///
/// On unless the host's settings turn it off (questions.md Q10, R11). The
/// screenshot folder is often the Desktop, which macOS guards: the first
/// read of it shows a prompt. So at the host's first settings the folder is
/// read once (`ScreenshotAccessGate`), and the prompt shows at start rather
/// than at the first screenshot; status `screenshotAccess` tells the host
/// the answer (Q11). The watcher runs only while access is granted. While
/// off, nothing here touches the folder, its preferences or its files; the
/// watcher does not even exist.
///
/// A screenshot takes the clipboard's path from the rules on: pause, the
/// user's skipped types, ignored apps (the Screenshot app's id) and the
/// size limit (S4), then the store and OCR. Pause, the file type, the
/// skipped types and the ignore list are checked before any file access;
/// the size before the content is loaded.
extension CapturePipeline {
  /// How often the screenshot folder setting is read again while history is
  /// on. The user can change it in the Screenshot app at any time and
  /// nothing tells the helper. Reading it costs one preference read and one
  /// `stat`, on the access worker. It never reads the folder again while
  /// access is denied.
  public static let screenshotCheckInterval: Duration = .seconds(60)

  func setScreenshotHistory(on: Bool) {
    guard screenshotSources != nil else { return }
    if on {
      if screenshotCheck == nil {
        screenshotSession = ScreenshotSession()
        screenshotCheck = sweepTicker.every(Self.screenshotCheckInterval) { [weak self] in
          self?.findScreenshotFolder(for: .folderCheck)
        }
      }
      findScreenshotFolder(for: .settings)
    } else {
      screenshotCheck?.cancel()
      screenshotCheck = nil
      screenshotAccess(.turnedOff)
      // Screenshots already waiting on the worker see this and are dropped
      // before any read, also when history is turned on again before they
      // run (the new "on" has a new session).
      screenshotSession?.end()
      screenshotSession = nil
    }
  }

  /// Why the folder is being found: the host's settings (turned on, or sent
  /// again) or the minute check.
  enum ScreenshotFolderLookup: Sendable {
    case settings
    case folderCheck
  }

  /// Finds the screenshot folder on the access worker (the location
  /// preference and a `stat`, which can hang on a network volume; review
  /// round 1), then feeds the gate on the main actor. One lookup runs at a
  /// time, so jobs do not pile up behind a hung volume (B2):
  /// - a minute check while one runs is skipped (the next minute asks
  ///   again);
  /// - settings while one runs are folded into one more lookup after it,
  ///   so the host's settings still get a fresh answer.
  /// A lookup always counts as done when it ends, also when its answer is
  /// dropped because history was turned off (or off and on) meanwhile;
  /// otherwise later minute checks would stop and a moved folder would
  /// never be noticed (R11 review round 2, finding 1).
  func findScreenshotFolder(for reason: ScreenshotFolderLookup) {
    guard let sources = screenshotSources, let session = screenshotSession else { return }
    guard !screenshotLookupRunning else {
      if reason == .settings { screenshotSettingsLookupWanted = true }
      return
    }
    screenshotLookupRunning = true
    let settings = sources.settings
    let probe = sources.access
    let home = sources.home
    sources.accessWorker.run(
      {
        ScreenshotLocation.resolve(
          setting: settings.configuredLocation(), home: home,
          isDirectory: { probe.isDirectory($0) })
      },
      then: { [weak self] folder in
        guard let self else { return }
        self.screenshotLookupRunning = false
        if session === self.screenshotSession {
          switch reason {
          case .settings: self.screenshotAccess(.turnedOn(folder))
          case .folderCheck: self.screenshotAccess(.folderCheck(folder))
          }
        }
        if self.screenshotSettingsLookupWanted {
          self.screenshotSettingsLookupWanted = false
          self.findScreenshotFolder(for: .settings)
        }
      })
  }

  /// Status `screenshotAccess`. `nil` when this helper has no screenshot
  /// history. While history is on but the folder is still being found (the
  /// first lookup), `notAsked` with no folder.
  var screenshotAccessStatus: ToteProtocol.ScreenshotAccess? {
    guard screenshotSources != nil else { return nil }
    if screenshotSession != nil, !screenshotGate.isOn {
      return ToteProtocol.ScreenshotAccess(state: .notAsked)
    }
    return ToteProtocol.ScreenshotAccess(screenshotGate)
  }

  /// Feeds the gate and does what it decides. Sends a fresh status when the
  /// access state or folder changed, so the host hears of a denial now.
  func screenshotAccess(_ event: ScreenshotAccessGate.Event) {
    let before = (screenshotGate.access, screenshotGate.folder)
    let actions = screenshotGate.handle(event, now: captureClock.uptime())
    if before != (screenshotGate.access, screenshotGate.folder) { onChange?() }
    for action in actions { perform(action) }
  }

  private func perform(_ action: ScreenshotAccessGate.Action) {
    guard let sources = screenshotSources else { return }
    switch action {
    case .probe(let folder, let token):
      let probe = sources.access
      sources.accessWorker.run(
        { probe.read(folder) },
        then: { [weak self] result in self?.screenshotAccess(.probed(token: token, result)) })
    case .watch(let folder):
      if let screenshotWatcher {
        // Started before, but the folder could not be watched then
        // (`start(in:)` gives up quietly): try again. A watch still
        // starting on the worker is left alone (`start(in:)` checks).
        if screenshotWatcher.folder == nil { screenshotWatcher.start(in: folder) }
        return
      }
      let relay = ScreenshotRelay()
      relay.pipeline = self
      // The watch start and every file check run on the access worker
      // (B2), like the folder lookup and the access read.
      let watcher = ScreenshotWatcher(
        fileSystem: sources.fileSystem, events: sources.events, sink: relay,
        worker: sources.accessWorker, now: sources.now)
      screenshotWatcher = watcher
      watcher.start(in: folder)
    case .stopWatch:
      screenshotWatcher?.stop()
      screenshotWatcher = nil
    }
  }

  func handle(_ screenshot: Screenshot) {
    guard let rules, let files = screenshotSources?.files, let session = screenshotSession
    else { return }
    // A screen recording has the screen capture mark too and can be
    // gigabytes: decided by the name, never read.
    guard let type = ScreenshotClip.imageType(of: screenshot.url) else { return }
    // Pause, skipped types and the ignore list need no file access. The
    // size is checked on the worker, before the content is read.
    let early = CaptureFilter.decide(
      CopyCandidate(types: [type.identifier], sourceAppBundleID: ScreenshotClip.sourceApp),
      rules: rules)
    if case .skip(let reason) = early {
      report(.skippedByRules(reason))
      return
    }
    let store = self.store
    let url = screenshot.url
    worker.run(
      {
        Self.processScreenshot(
          url, type: type, rules: rules, files: files, store: store, isOn: session.isOn)
      },
      then: { [weak self] outcome in
        guard let self, let outcome else { return }
        self.finish(outcome)
        // Access may have been taken back in System Settings: ask the gate
        // to read the folder again (silent; macOS keeps the answer).
        if outcome.event == .failed(.screenshotRead) { self.screenshotAccess(.readFailed) }
      })
  }

  /// Size rule, then the read, then the store, for one screenshot file.
  /// Runs on the worker. `nil` when screenshot history was turned off while
  /// the file waited: nothing is read, nothing reported.
  nonisolated static func processScreenshot(
    _ url: URL, type: UTType, rules: CaptureRules, files: any ScreenshotFileReader,
    store: ClipStore, isOn: @Sendable () -> Bool
  ) -> Outcome? {
    guard isOn() else { return nil }
    guard let byteCount = try? files.byteCount(of: url) else {
      return Outcome(event: .failed(.screenshotRead), count: nil)
    }
    let candidate = CopyCandidate(
      types: [type.identifier], sourceAppBundleID: ScreenshotClip.sourceApp, byteCount: byteCount)
    if case .skip(let reason) = CaptureFilter.decide(candidate, rules: rules) {
      return Outcome(event: .skippedByRules(reason), count: nil)
    }
    guard let data = try? files.contents(of: url),
      let clip = ScreenshotClip.newClip(file: url, data: data)
    else { return Outcome(event: .failed(.screenshotRead), count: nil) }
    return insert(clip, into: store)
  }
}

/// The watcher holds its sink strongly and the pipeline holds the watcher,
/// so the sink points back to the pipeline weakly to avoid a cycle.
@MainActor private final class ScreenshotRelay: ScreenshotSink {
  weak var pipeline: CapturePipeline?

  func didFindScreenshot(_ screenshot: Screenshot) { pipeline?.handle(screenshot) }
}

/// One period of screenshot history being on. Jobs on the worker hold it and
/// check it before they touch the file, so turning history off drops the
/// screenshots still waiting.
final class ScreenshotSession: Sendable {
  private let on = OSAllocatedUnfairLock(initialState: true)

  @Sendable func isOn() -> Bool { on.withLock { $0 } }

  func end() { on.withLock { $0 = false } }
}
