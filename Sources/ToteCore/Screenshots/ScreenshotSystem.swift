import Foundation

/// Which file a folder event is about. Two paths with the same identity are
/// the same file (a rename keeps it), so a screenshot the user renames in
/// Finder is not found twice.
public struct FileIdentity: Hashable, Sendable {
  public var device: UInt64
  public var inode: UInt64

  public init(device: UInt64, inode: UInt64) {
    self.device = device
    self.inode = inode
  }
}

/// What the watcher needs to know about one file. No content.
public struct ScreenshotFileInfo: Sendable, Equatable {
  public var identity: FileIdentity
  /// A plain file: not a folder, link or package.
  public var isRegularFile: Bool
  /// A dot name or the hidden flag. macOS writes a screenshot to a hidden
  /// temp file first and then renames it, so the temp file is skipped.
  public var isHidden: Bool
  public var createdAt: Date
  /// The file has the `kMDItemIsScreenCapture` mark that macOS puts on
  /// every screenshot it saves.
  public var isScreenCapture: Bool

  public init(
    identity: FileIdentity, isRegularFile: Bool, isHidden: Bool, createdAt: Date,
    isScreenCapture: Bool
  ) {
    self.identity = identity
    self.isRegularFile = isRegularFile
    self.isHidden = isHidden
    self.createdAt = createdAt
    self.isScreenCapture = isScreenCapture
  }
}

/// The file system, as the screenshot watcher needs it (AGENTS.md rule 2).
/// Production uses `SystemScreenshotFileSystem`; tests use a fake.
@MainActor public protocol ScreenshotFileSystem: AnyObject {
  /// Whether the path is an existing folder (links followed).
  func isDirectory(_ url: URL) -> Bool
  /// The entries of a folder, or `nil` when it cannot be listed.
  func contents(of folder: URL) -> [URL]?
  /// The file at the path, or `nil` when there is none.
  func info(at url: URL) -> ScreenshotFileInfo?
}

/// Something happened in a watched folder.
public enum FolderEvent: Sendable, Equatable {
  /// The item at this path was created, renamed, changed, or removed.
  case changed(URL)
  /// Events were lost; look at the whole folder again.
  case rescan
}

/// Change events for a folder (AGENTS.md rule 2). Production uses
/// `FSEventsFolderEventSource`; tests send events by hand.
@MainActor public protocol FolderEventSource: AnyObject {
  /// Starts watching `folder`. Events come on the main actor. Returns `nil`
  /// when the folder cannot be watched.
  func watch(_ folder: URL, onEvents: @escaping @MainActor ([FolderEvent]) -> Void)
    -> (any CaptureCancellable)?
}

/// The screenshot settings macOS keeps (AGENTS.md rule 2).
public protocol ScreenshotSettingsSource: Sendable {
  /// The raw `com.apple.screencapture location` value, or `nil` when the
  /// user never changed it.
  func configuredLocation() -> String?
}

/// A screenshot the watcher found.
public struct Screenshot: Sendable, Equatable {
  public var url: URL
  public var identity: FileIdentity

  public init(url: URL, identity: FileIdentity) {
    self.url = url
    self.identity = identity
  }
}

/// Gets each screenshot the watcher finds, once, on the main actor. The
/// helper's adapter (W1) reads the file off the main actor and stores it.
@MainActor public protocol ScreenshotSink: AnyObject {
  func didFindScreenshot(_ screenshot: Screenshot)
}
