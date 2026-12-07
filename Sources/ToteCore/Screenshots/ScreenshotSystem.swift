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
///
/// Called on the access worker, never on the main actor (B2): the folder
/// can be on a network volume that stops answering, and a `stat` there must
/// not freeze the shelf or the protocol.
public protocol ScreenshotFileSystem: Sendable {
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
public protocol FolderEventSource: Sendable {
  /// Starts watching `folder`. Called on the access worker, never on the
  /// main actor (B2): starting a watch resolves the folder's real path,
  /// which touches the volume. Events come on the main actor. Returns `nil`
  /// when the folder cannot be watched.
  func watch(_ folder: URL, onEvents: @escaping @MainActor @Sendable ([FolderEvent]) -> Void)
    -> (any FolderWatch)?
}

/// A running folder watch. Made on the access worker, cancelled on the main
/// actor.
public protocol FolderWatch: AnyObject, Sendable {
  func cancel()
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

/// Gets each screenshot the watcher finds, once, on the main actor.
/// `CapturePipeline` (W2) reads the file off the main actor and stores it.
@MainActor public protocol ScreenshotSink: AnyObject {
  func didFindScreenshot(_ screenshot: Screenshot)
}

/// Reads a screenshot file (AGENTS.md rule 2). Called off the main actor, on
/// the pipeline's worker. Production uses `SystemScreenshotFileReader`;
/// tests use a fake that records every read.
public protocol ScreenshotFileReader: Sendable {
  /// The file's size in bytes, read before its content so the size rule
  /// (S4) can refuse a file without loading it.
  func byteCount(of url: URL) throws -> Int
  func contents(of url: URL) throws -> Data
}

/// Everything screenshot history needs from the system, handed to
/// `CapturePipeline` by the helper. Building it touches nothing: no folder,
/// no preference, no file is read until the host's settings turn screenshot
/// history on.
public struct ScreenshotSources {
  public var settings: any ScreenshotSettingsSource
  public var fileSystem: any ScreenshotFileSystem
  public var events: any FolderEventSource
  public var files: any ScreenshotFileReader
  /// Reads the folder for access (R11).
  public var access: any ScreenshotFolderProbe
  /// Runs `access` reads. Not the capture worker: a read can wait while the
  /// macOS prompt is open, and copies must still be stored meanwhile.
  public var accessWorker: any PipelineWorker
  public var home: URL
  public var now: @Sendable () -> Date

  public init(
    settings: any ScreenshotSettingsSource, fileSystem: any ScreenshotFileSystem,
    events: any FolderEventSource, files: any ScreenshotFileReader,
    access: any ScreenshotFolderProbe, accessWorker: any PipelineWorker, home: URL,
    now: @escaping @Sendable () -> Date = Date.init
  ) {
    self.settings = settings
    self.fileSystem = fileSystem
    self.events = events
    self.files = files
    self.access = access
    self.accessWorker = accessWorker
    self.home = home
    self.now = now
  }
}
