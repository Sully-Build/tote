import Foundation

/// Finds new screenshots in the folder macOS saves them to (DESIGN.md
/// section 2, "Screenshot history"). Screenshots copied to the clipboard
/// only come in through the clipboard watcher instead.
///
/// A file counts when it is a plain, visible file directly in the folder,
/// has the `kMDItemIsScreenCapture` mark, and was made after `start()`.
/// - The mark, not the name: users rename screenshots, the name changes
///   with the language, and other files can look like one.
/// - Visible only: macOS writes a hidden temp file and then renames it into
///   place, so a file is acted on only at its final name, after the rename.
/// - Made after start: what was there before Tote ran, or an old screenshot
///   the user moves in, is not a new screenshot (as with the clipboard).
/// Each file (by identity, not path) is reported once, so a rename in Finder
/// does not report it again.
@MainActor public final class ScreenshotWatcher {
  private let settings: any ScreenshotSettingsSource
  private let fileSystem: any ScreenshotFileSystem
  private let events: any FolderEventSource
  private let sink: any ScreenshotSink
  private let home: URL
  private let now: @Sendable () -> Date

  /// The folder being watched, or `nil` when the watcher is not running.
  public private(set) var folder: URL?
  private var watch: (any CaptureCancellable)?
  private var startedAt = Date.distantFuture
  private var reported: Set<FileIdentity> = []

  public init(
    settings: any ScreenshotSettingsSource, fileSystem: any ScreenshotFileSystem,
    events: any FolderEventSource, sink: any ScreenshotSink, home: URL,
    now: @escaping @Sendable () -> Date = Date.init
  ) {
    self.settings = settings
    self.fileSystem = fileSystem
    self.events = events
    self.sink = sink
    self.home = home
    self.now = now
  }

  /// Starts watching the screenshot folder. Does nothing when running.
  public func start() {
    start(in: currentLocation())
  }

  /// Starts watching `target`, the folder the caller already resolved (and,
  /// in the pipeline, checked for access, R11). Does nothing when running.
  public func start(in target: URL) {
    guard folder == nil else { return }
    // A late event from an old watch is harmless: after `stop()` there is no
    // folder, and after a move its paths are not in the new folder.
    guard
      let watch = events.watch(
        target,
        onEvents: { [weak self] events in
          self?.handle(events)
        })
    else { return }
    self.watch = watch
    folder = target
    startedAt = now()
  }

  public func stop() {
    watch?.cancel()
    watch = nil
    folder = nil
  }

  /// Reads the screenshot location again and moves the watch when it
  /// changed. The user can change it in the Screenshot app at any time; the
  /// helper calls this now and then. A stopped watcher stays stopped.
  public func refreshLocation() {
    guard let folder, currentLocation() != folder else { return }
    stop()
    start()
  }

  private func currentLocation() -> URL {
    ScreenshotLocation.resolve(
      setting: settings.configuredLocation(), home: home,
      isDirectory: { [fileSystem] in fileSystem.isDirectory($0) })
  }

  private func handle(_ events: [FolderEvent]) {
    guard let folder else { return }
    for event in events {
      switch event {
      case .changed(let url):
        guard url.deletingLastPathComponent().standardizedFileURL.path == folder.path else {
          continue
        }
        check(url)
      case .rescan:
        for url in fileSystem.contents(of: folder) ?? [] { check(url) }
      }
    }
  }

  private func check(_ url: URL) {
    guard let info = fileSystem.info(at: url),
      info.isRegularFile, !info.isHidden, info.isScreenCapture,
      info.createdAt >= startedAt.addingTimeInterval(-Self.clockSlack),
      !reported.contains(info.identity)
    else { return }
    reported.insert(info.identity)
    sink.didFindScreenshot(Screenshot(url: url, identity: info.identity))
  }

  /// File times are kept to the second on some volumes, so a screenshot
  /// taken in the same second as `start()` can look a little older.
  static let clockSlack: TimeInterval = 1
}
