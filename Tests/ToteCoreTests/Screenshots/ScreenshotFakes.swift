import Foundation
import os

@testable import ToteCore

/// A file system in memory. Each file has an identity, so a test can rename
/// a file and keep it the same file.
@MainActor final class FakeFileSystem: ScreenshotFileSystem {
  var files: [String: ScreenshotFileInfo] = [:]
  var folders: Set<String> = []
  var listable = true
  /// Every call the watcher made. W2: with screenshot history off, this
  /// stays 0, so the screenshot folder (often the Desktop) is never touched.
  private(set) var calls = 0
  private var nextInode: UInt64 = 100

  /// Adds a file and returns its identity.
  @discardableResult
  func add(
    _ path: String, createdAt: Date, marked: Bool = true, hidden: Bool? = nil,
    regular: Bool = true
  ) -> FileIdentity {
    nextInode += 1
    let identity = FileIdentity(device: 1, inode: nextInode)
    files[path] = ScreenshotFileInfo(
      identity: identity, isRegularFile: regular,
      isHidden: hidden ?? URL(fileURLWithPath: path).lastPathComponent.hasPrefix("."),
      createdAt: createdAt, isScreenCapture: marked)
    return identity
  }

  func rename(_ from: String, to: String) {
    guard var info = files.removeValue(forKey: from) else { return }
    info.isHidden = URL(fileURLWithPath: to).lastPathComponent.hasPrefix(".")
    files[to] = info
  }

  func isDirectory(_ url: URL) -> Bool {
    calls += 1
    return folders.contains(url.path)
  }

  func contents(of folder: URL) -> [URL]? {
    calls += 1
    guard listable else { return nil }
    return files.keys.sorted()
      .map { URL(fileURLWithPath: $0) }
      .filter { $0.deletingLastPathComponent().path == folder.path }
  }

  func info(at url: URL) -> ScreenshotFileInfo? {
    calls += 1
    return files[url.path]
  }
}

/// Folder events sent by hand.
@MainActor final class FakeFolderEvents: FolderEventSource {
  final class Handle: CaptureCancellable {
    var cancelled = false
    func cancel() { cancelled = true }
  }

  typealias Watch = (folder: URL, handler: @MainActor ([FolderEvent]) -> Void, handle: Handle)
  private(set) var watches: [Watch] = []
  var refuses = false

  var watchedFolders: [String] { watches.map(\.folder.path) }
  var activeFolders: [String] { watches.filter { !$0.handle.cancelled }.map(\.folder.path) }

  func watch(_ folder: URL, onEvents: @escaping @MainActor ([FolderEvent]) -> Void)
    -> (any CaptureCancellable)?
  {
    guard !refuses else { return nil }
    let handle = Handle()
    watches.append((folder, onEvents, handle))
    return handle
  }

  /// Delivers events to every watch, cancelled or not, like a late callback
  /// already on its way.
  func send(_ events: [FolderEvent]) {
    for watch in watches { watch.handler(events) }
  }

  func changed(_ paths: String...) {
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
    try state.withLock { state in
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

/// The folder access read (R11). Answers `readable` unless a test sets
/// another answer for a folder, and records each folder read, so a test can
/// count the reads that could show a macOS prompt. Never touches a real
/// folder.
final class FakeFolderProbe: ScreenshotFolderProbe {
  private let state = OSAllocatedUnfairLock<
    (answers: [String: FolderReadResult], reads: [String])
  >(initialState: ([:], []))

  func answer(_ path: String, _ result: FolderReadResult) {
    state.withLock { $0.answers[path] = result }
  }

  var reads: [String] { state.withLock { $0.reads } }

  func read(_ folder: URL) -> FolderReadResult {
    state.withLock {
      $0.reads.append(folder.path)
      return $0.answers[folder.path] ?? .readable
    }
  }
}
