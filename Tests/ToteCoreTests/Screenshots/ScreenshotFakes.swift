import Foundation
import os

@testable import ToteCore

/// Holds calls off the main thread until `release()` (a network volume
/// that stopped answering). A call on the main thread is never held: it is
/// counted in `mainThreadCalls` and goes on at once, so a call on the wrong
/// thread fails the test instead of hanging the run. A held call waits 300 s
/// at the most (a hang limit far above any load). `calls` counts every
/// call, for tests that wait on a real queue (ENV-5: a count, no clock).
final class OffMainHold: Sendable {
  private let holding = OSAllocatedUnfairLock(initialState: false)
  private let onMain = OSAllocatedUnfairLock(initialState: 0)
  private let gate = DispatchSemaphore(value: 0)
  let calls = CountSignal()

  var mainThreadCalls: Int { onMain.withLock { $0 } }

  func hold() { holding.withLock { $0 = true } }

  func release() {
    holding.withLock { $0 = false }
    gate.signal()
  }

  /// Called at the start of each faked system call.
  func pass() {
    let isMain = Thread.isMainThread
    if isMain { onMain.withLock { $0 += 1 } }
    calls.add()
    if !isMain, holding.withLock({ $0 }) { _ = gate.wait(timeout: .now() + 300) }
  }
}

/// A file system in memory. Each file has an identity, so a test can rename
/// a file and keep it the same file. Thread-safe: the watcher calls it on
/// the access worker (B2).
final class FakeFileSystem: ScreenshotFileSystem {
  private struct State {
    var files: [String: ScreenshotFileInfo] = [:]
    var listable = true
    var calls = 0
    var nextInode: UInt64 = 100
  }

  private let state = OSAllocatedUnfairLock(initialState: State())
  /// Holds `contents` and `info` off the main thread (B2).
  let hold = OffMainHold()

  var files: [String: ScreenshotFileInfo] {
    get { state.withLock { $0.files } }
    set { state.withLock { $0.files = newValue } }
  }

  var listable: Bool {
    get { state.withLock { $0.listable } }
    set { state.withLock { $0.listable = newValue } }
  }

  /// Every call the watcher made. W2: with screenshot history off, this
  /// stays 0, so the screenshot folder (often the Desktop) is never touched.
  var calls: Int { state.withLock { $0.calls } }

  /// Adds a file and returns its identity.
  @discardableResult
  func add(
    _ path: String, createdAt: Date, marked: Bool = true, hidden: Bool? = nil,
    regular: Bool = true
  ) -> FileIdentity {
    state.withLock { state in
      state.nextInode += 1
      let identity = FileIdentity(device: 1, inode: state.nextInode)
      state.files[path] = ScreenshotFileInfo(
        identity: identity, isRegularFile: regular,
        isHidden: hidden ?? URL(fileURLWithPath: path).lastPathComponent.hasPrefix("."),
        createdAt: createdAt, isScreenCapture: marked)
      return identity
    }
  }

  func rename(_ from: String, to: String) {
    state.withLock { state in
      guard var info = state.files.removeValue(forKey: from) else { return }
      info.isHidden = URL(fileURLWithPath: to).lastPathComponent.hasPrefix(".")
      state.files[to] = info
    }
  }

  func contents(of folder: URL) -> [URL]? {
    hold.pass()
    return state.withLock { state in
      state.calls += 1
      guard state.listable else { return nil }
      return state.files.keys.sorted()
        .map { URL(fileURLWithPath: $0) }
        .filter { $0.deletingLastPathComponent().path == folder.path }
    }
  }

  func info(at url: URL) -> ScreenshotFileInfo? {
    hold.pass()
    return state.withLock { state in
      state.calls += 1
      return state.files[url.path]
    }
  }
}

/// Folder events sent by hand. Thread-safe: the watcher starts a watch on
/// the access worker (B2); events are sent on the main actor.
final class FakeFolderEvents: FolderEventSource {
  final class Handle: FolderWatch {
    private let state = OSAllocatedUnfairLock(initialState: false)
    var cancelled: Bool { state.withLock { $0 } }
    func cancel() { state.withLock { $0 = true } }
  }

  struct Watch: Sendable {
    var folder: URL
    var handler: @MainActor @Sendable ([FolderEvent]) -> Void
    var handle: Handle
  }

  private struct State {
    var watches: [Watch] = []
    var refuses = false
  }

  private let state = OSAllocatedUnfairLock(initialState: State())
  /// Counts watches started, for a test that waits on a real queue (ENV-5:
  /// a count, not a clock).
  let started = CountSignal()
  /// Holds `watch` off the main thread (B2).
  let hold = OffMainHold()

  var watches: [Watch] { state.withLock { $0.watches } }

  var refuses: Bool {
    get { state.withLock { $0.refuses } }
    set { state.withLock { $0.refuses = newValue } }
  }

  var watchedFolders: [String] { watches.map(\.folder.path) }
  var activeFolders: [String] { watches.filter { !$0.handle.cancelled }.map(\.folder.path) }

  func watch(_ folder: URL, onEvents: @escaping @MainActor @Sendable ([FolderEvent]) -> Void)
    -> (any FolderWatch)?
  {
    hold.pass()
    let handle = Handle()
    let added = state.withLock { state -> Bool in
      guard !state.refuses else { return false }
      state.watches.append(Watch(folder: folder, handler: onEvents, handle: handle))
      return true
    }
    guard added else { return nil }
    started.add()
    return handle
  }

  /// Delivers events to every watch, cancelled or not, like a late callback
  /// already on its way.
  @MainActor func send(_ events: [FolderEvent]) {
    for watch in watches { watch.handler(events) }
  }

  @MainActor func changed(_ paths: String...) {
    send(paths.map { .changed(URL(fileURLWithPath: $0)) })
  }
}

final class FakeScreenshotSettings: ScreenshotSettingsSource {
  private let value = OSAllocatedUnfairLock<(location: String?, reads: Int)>(
    initialState: (nil, 0))

  var location: String? {
    get { value.withLock { $0.location } }
    set { value.withLock { $0.location = newValue } }
  }

  var reads: Int { value.withLock { $0.reads } }

  func configuredLocation() -> String? {
    value.withLock {
      $0.reads += 1
      return $0.location
    }
  }
}

/// Screenshot file bytes by path. Records every size and content read, so a
/// test can prove a file was never read.
final class FakeScreenshotFiles: ScreenshotFileReader {
  struct Unreadable: Error {}

  private let state = OSAllocatedUnfairLock<
    (files: [String: Data], sizeReads: [String], contentReads: [String])
  >(initialState: ([:], [], []))

  /// Puts a file's bytes in place. `nil` makes every read of it throw.
  func set(_ path: String, _ data: Data?) {
    state.withLock { $0.files[path] = data }
  }

  /// Counts content reads, for a test that waits on a real queue (ENV-5).
  let contentSignal = CountSignal()

  var sizeReads: [String] { state.withLock { $0.sizeReads } }
  var contentReads: [String] { state.withLock { $0.contentReads } }
  var anyRead: Bool { !sizeReads.isEmpty || !contentReads.isEmpty }

  func byteCount(of url: URL) throws -> Int {
    try state.withLock { state in
      state.sizeReads.append(url.path)
      guard let data = state.files[url.path] else { throw Unreadable() }
      return data.count
    }
  }

  func contents(of url: URL) throws -> Data {
    defer { contentSignal.add() }
    return try state.withLock { state in
      state.contentReads.append(url.path)
      guard let data = state.files[url.path] else { throw Unreadable() }
      return data
    }
  }
}

@MainActor final class RecordingScreenshotSink: ScreenshotSink {
  private(set) var found: [Screenshot] = []
  func didFindScreenshot(_ screenshot: Screenshot) { found.append(screenshot) }
  var paths: [String] { found.map(\.url.path) }
}

/// The folder access read and the folder lookup (R11). Answers `readable`
/// unless a test sets another answer for a folder, and records each folder
/// read, so a test can count the reads that could show a macOS prompt.
/// `isDirectory` answers from `folders`, records whether it ran on the main
/// thread, and can be held (a hung network volume). Never touches a real
/// folder.
final class FakeFolderProbe: ScreenshotFolderProbe {
  private struct State {
    var answers: [String: FolderReadResult] = [:]
    var reads: [String] = []
    var folders: Set<String> = []
    var lookups = 0
    var lookupsOnMain = 0
  }

  private let state = OSAllocatedUnfairLock(initialState: State())
  private let gate = DispatchSemaphore(value: 0)
  private let holding = OSAllocatedUnfairLock(initialState: false)

  func answer(_ path: String, _ result: FolderReadResult) {
    state.withLock { $0.answers[path] = result }
  }

  var reads: [String] { state.withLock { $0.reads } }

  var folders: Set<String> {
    get { state.withLock { $0.folders } }
    set { state.withLock { $0.folders = newValue } }
  }

  /// Counts `isDirectory` calls, for a test that waits on a real queue
  /// (ENV-5: a count, not a clock).
  let lookupSignal = CountSignal()

  /// `isDirectory` calls, and how many of them ran on the main thread.
  var lookups: Int { state.withLock { $0.lookups } }
  var lookupsOnMain: Int { state.withLock { $0.lookupsOnMain } }

  /// From now on `isDirectory` waits until `release()`, off the main thread
  /// only: a call on the main thread is counted in `lookupsOnMain` and
  /// answers at once, so a wrong thread fails the test instead of hanging
  /// the run. The wait ends after 300 s at the latest (a hang limit, far
  /// above any load the gate sees).
  func hold() { holding.withLock { $0 = true } }

  func release() {
    holding.withLock { $0 = false }
    gate.signal()
  }

  func read(_ folder: URL) -> FolderReadResult {
    state.withLock {
      $0.reads.append(folder.path)
      return $0.answers[folder.path] ?? .readable
    }
  }

  func isDirectory(_ url: URL) -> Bool {
    let onMain = Thread.isMainThread
    state.withLock {
      $0.lookups += 1
      if onMain { $0.lookupsOnMain += 1 }
    }
    lookupSignal.add()
    if !onMain, holding.withLock({ $0 }) { _ = gate.wait(timeout: .now() + 300) }
    return state.withLock { $0.folders.contains(url.path) }
  }
}
