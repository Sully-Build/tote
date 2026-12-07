import Foundation
import UniformTypeIdentifiers
import os

/// Screenshot history (DESIGN.md section 2; S14's watcher, wired in W2).
///
/// Off unless the host's settings turn it on (questions.md Q10): the
/// screenshot folder is often the Desktop, which macOS guards, and the
/// first read of it shows a prompt. While off, nothing here touches the
/// folder, its preferences or its files; the watcher does not even exist.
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
  /// `stat`.
  public static let screenshotCheckInterval: Duration = .seconds(60)

  func setScreenshotHistory(on: Bool) {
    guard let sources = screenshotSources else { return }
    if on {
      if let screenshotWatcher {
        checkScreenshotFolder(screenshotWatcher)
        return
      }
      let relay = ScreenshotRelay()
      relay.pipeline = self
      let watcher = ScreenshotWatcher(
        settings: sources.settings, fileSystem: sources.fileSystem, events: sources.events,
        sink: relay, home: sources.home, now: sources.now)
      screenshotWatcher = watcher
      screenshotSession = ScreenshotSession()
      watcher.start()
      screenshotCheck = sweepTicker.every(Self.screenshotCheckInterval) { [weak self] in
        guard let self, let watcher = self.screenshotWatcher else { return }
        self.checkScreenshotFolder(watcher)
      }
    } else {
      screenshotCheck?.cancel()
      screenshotCheck = nil
      screenshotWatcher?.stop()
      screenshotWatcher = nil
      // Screenshots already waiting on the worker see this and are dropped
      // before any read, also when history is turned on again before they
      // run (the new "on" has a new session).
      screenshotSession?.end()
      screenshotSession = nil
    }
  }

  /// Follows a moved folder, and starts a watch that could not start before
  /// (`ScreenshotWatcher.start()` gives up quietly when the folder cannot be
  /// watched).
  private func checkScreenshotFolder(_ watcher: ScreenshotWatcher) {
    if watcher.folder == nil {
      watcher.start()
    } else {
      watcher.refreshLocation()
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
        if let outcome { self?.finish(outcome) }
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
