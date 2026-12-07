import Foundation
import os

@testable import ToteCore

/// A file system in memory. Each file has an identity, so a test can rename
/// a file and keep it the same file.
@MainActor final class FakeFileSystem: ScreenshotFileSystem {
  var files: [String: ScreenshotFileInfo] = [:]
  var folders: Set<String> = []
  var listable = true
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

  func isDirectory(_ url: URL) -> Bool { folders.contains(url.path) }

  func contents(of folder: URL) -> [URL]? {
    guard listable else { return nil }
    return files.keys.sorted()
      .map { URL(fileURLWithPath: $0) }
      .filter { $0.deletingLastPathComponent().path == folder.path }
  }

  func info(at url: URL) -> ScreenshotFileInfo? { files[url.path] }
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
  private let value = OSAllocatedUnfairLock<String?>(initialState: nil)

  var location: String? {
    get { value.withLock { $0 } }
    set { value.withLock { $0 = newValue } }
  }

  func configuredLocation() -> String? { location }
}

@MainActor final class RecordingScreenshotSink: ScreenshotSink {
  private(set) var found: [Screenshot] = []
  func didFindScreenshot(_ screenshot: Screenshot) { found.append(screenshot) }
  var paths: [String] { found.map(\.url.path) }
}
