import Foundation
import Testing
import os

@testable import ToteCore

/// Runs each job at once, on the caller's thread (the main actor in these
/// tests), so a test sees the result as soon as the copy is polled.
final class ImmediateWorker: PipelineWorker {
  func run<T: Sendable>(
    _ job: @escaping @Sendable () -> T, then: @escaping @MainActor @Sendable (T) -> Void
  ) {
    let result = job()
    MainActor.assumeIsolated { then(result) }
  }
}

/// Holds jobs until the test runs them, to prove what runs off the main
/// actor and in which order.
final class HeldWorker: PipelineWorker, @unchecked Sendable {
  // Only touched from the main actor in tests.
  private var held: [() -> Void] = []

  var count: Int { held.count }

  func run<T: Sendable>(
    _ job: @escaping @Sendable () -> T, then: @escaping @MainActor @Sendable (T) -> Void
  ) {
    held.append {
      let result = job()
      MainActor.assumeIsolated { then(result) }
    }
  }

  /// Runs only the job added last (to answer a later request while an
  /// earlier one, such as a read with the prompt open, still waits).
  func runLast() {
    guard let job = held.popLast() else { return }
    job()
  }

  func runAll() {
    let jobs = held
    held = []
    for job in jobs { job() }
  }

  /// Runs jobs, and the jobs they add, until none is left. Records an
  /// issue (and stops) after `limit` rounds, so a job that keeps adding
  /// jobs fails the test instead of hanging it.
  func drain(limit: Int = 50) {
    for _ in 0..<limit {
      if held.isEmpty { return }
      runAll()
    }
    Issue.record("jobs still left after \(limit) rounds")
  }
}

/// Everything a pipeline test needs, with every system part faked.
@MainActor final class PipelineRig {
  typealias P = ToteProtocol

  let pasteboard = FakePasteboard()
  let frontmost = FakeFrontmostApp(SourceApp(bundleID: "com.apple.TextEdit", name: "TextEdit"))
  let captureClock = FakeCaptureClock()
  let pollTicker = FakeTicker()
  let sweepTicker = FakeTicker()
  let storeClock: ManualClock
  /// Screenshot history parts (W2). Used only by a rig made with
  /// `screenshots: true`.
  let shotFolders = FakeFileSystem()
  let shotEvents = FakeFolderEvents()
  let shotSettings = FakeScreenshotSettings()
  let shotFiles = FakeScreenshotFiles()
  /// Reads the folder for access (R11); answers on `accessWorker`.
  let shotProbe = FakeFolderProbe()
  /// When the screenshot watcher starts; files made after it are new.
  static let shotStart = Date(timeIntervalSince1970: 1_800_000_000)
  static let home = "/Users/test"
  static let desktop = "/Users/test/Desktop"
  let store: ClipStore
  let worker: any PipelineWorker
  let pipeline: CapturePipeline
  private(set) var events: [PipelineEvent] = []
  private(set) var changes = 0

  init(
    store: ClipStore, clock: ManualClock, worker: any PipelineWorker = ImmediateWorker(),
    ocr: (any OCRQueue)? = nil, screenshots: Bool = false,
    accessWorker: any PipelineWorker = ImmediateWorker()
  ) {
    self.store = store
    self.storeClock = clock
    self.worker = worker
    shotFolders.folders = [Self.desktop]
    shotProbe.folders = [Self.desktop]
    let start = Self.shotStart
    let sources =
      screenshots
      ? ScreenshotSources(
        settings: shotSettings, fileSystem: shotFolders, events: shotEvents, files: shotFiles,
        access: shotProbe, accessWorker: accessWorker,
        home: URL(fileURLWithPath: Self.home, isDirectory: true), now: { start })
      : nil
    pipeline = CapturePipeline(
      pasteboard: pasteboard, frontmost: frontmost, clock: captureClock, ticker: pollTicker,
      store: store, worker: worker, sweepTicker: sweepTicker, ocr: ocr, screenshots: sources)
    pipeline.onEvent = { [unowned self] in events.append($0) }
    pipeline.onChange = { [unowned self] in changes += 1 }
  }

  static func inMemory(
    worker: any PipelineWorker = ImmediateWorker(), ocr: (any OCRQueue)? = nil,
    screenshots: Bool = false, accessWorker: any PipelineWorker = ImmediateWorker()
  ) throws -> PipelineRig {
    let clock = ManualClock()
    return PipelineRig(
      store: try StoreFixtures.inMemoryStore(clock: clock), clock: clock, worker: worker, ocr: ocr,
      screenshots: screenshots, accessWorker: accessWorker)
  }

  /// A folder exists (for the screenshot location lookup, R11, and the
  /// watcher).
  func addShotFolder(_ path: String) {
    shotFolders.folders.insert(path)
    shotProbe.folders.insert(path)
  }

  /// macOS saves a screenshot in `folder` (marked, visible, made after the
  /// watcher started) and the folder event arrives.
  @discardableResult
  func takeScreenshot(
    _ name: String, in folder: String = PipelineRig.desktop, bytes: Data = Data([0x89, 0x50]),
    marked: Bool = true
  ) -> String {
    let path = folder + "/" + name
    shotFolders.add(path, createdAt: Self.shotStart.addingTimeInterval(5), marked: marked)
    shotFiles.set(path, bytes)
    shotEvents.changed(path)
    return path
  }

  /// Another app copies a PNG.
  func copyImage(_ bytes: Data = Data([0x89, 0x50, 0x4E, 0x47])) {
    pasteboard.copy([(.png, bytes)])
  }

  /// Another app copies plain text.
  func copyText(_ text: String, extra: [(PasteboardType, Data?)] = []) {
    pasteboard.copy([(.plainText, Data(utf8: text))] + extra)
  }

  /// One poll of the watcher, as its 250 ms timer would.
  func poll() { pollTicker.fire() }

  func settings(_ change: (inout P.Settings) -> Void = { _ in }) -> P.Settings {
    var settings = P.Settings.defaults
    change(&settings)
    return settings
  }

  var lastEvent: PipelineEvent? { events.last }

  func storedTexts() throws -> [String?] {
    try store.recentClips(limit: 100).map(\.text)
  }
}

/// Counts the drains the pipeline asks for; runs none.
final class CountingOCRQueue: OCRQueue {
  private let count = OSAllocatedUnfairLock(initialState: 0)

  var drains: Int { count.withLock { $0 } }

  func scheduleDrain() { count.withLock { $0 += 1 } }
}
