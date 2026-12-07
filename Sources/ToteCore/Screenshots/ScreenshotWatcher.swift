import Foundation

/// Finds new screenshots in the folder macOS saves them to (DESIGN.md
/// section 2, "Screenshot history"). Screenshots copied to the clipboard
/// only come in through the clipboard watcher instead.
///
/// A file counts when it is a plain, visible file directly in the folder,
/// has the `kMDItemIsScreenCapture` mark, and was made after `start(in:)`.
/// - The mark, not the name: users rename screenshots, the name changes
///   with the language, and other files can look like one.
/// - Visible only: macOS writes a hidden temp file and then renames it into
///   place, so a file is acted on only at its final name, after the rename.
/// - Made after start: what was there before Tote ran, or an old screenshot
///   the user moves in, is not a new screenshot (as with the clipboard).
/// Each file (by identity, not path) is reported once, so a rename in Finder
/// does not report it again.
///
/// Every call that touches the volume (starting the watch, which resolves
/// the folder's real path, and each file check or folder listing) runs on
/// `worker`, never on the main actor (B2): the folder can be on a network
/// volume that stops answering, and the shelf and the protocol must not
/// wait for it. The decisions (which file counts, which was reported) stay
/// here on the main actor, in event order, because the worker is serial.
@MainActor public final class ScreenshotWatcher {
  private let fileSystem: any ScreenshotFileSystem
  private let events: any FolderEventSource
  private let sink: any ScreenshotSink
  private let worker: any PipelineWorker
  private let now: @Sendable () -> Date

  /// The folder being watched, or `nil` when the watcher is not running
  /// (also while the watch is still starting on the worker).
  public private(set) var folder: URL?
  /// The folder a watch is being started on.
  private var starting: URL?
  private var watch: (any FolderWatch)?
  /// Bumped by every start and stop, so work that comes back from the worker
  /// after a stop (or for an older watch) is dropped.
  private var generation = 0
  private var startedAt = Date.distantFuture
  private var reported: Set<FileIdentity> = []

  public init(
    fileSystem: any ScreenshotFileSystem, events: any FolderEventSource,
    sink: any ScreenshotSink, worker: any PipelineWorker,
    now: @escaping @Sendable () -> Date = Date.init
  ) {
    self.fileSystem = fileSystem
    self.events = events
    self.sink = sink
    self.worker = worker
    self.now = now
  }

  /// Starts watching `target`, the folder the caller already resolved (and,
  /// in the pipeline, checked for access, R11). Does nothing when running
  /// or starting. When the folder cannot be watched, the watcher stays
  /// stopped (`folder == nil`) and the caller may try again later.
  public func start(in target: URL) {
    guard folder == nil, starting == nil else { return }
    generation += 1
    let current = generation
    starting = target
    // Files made from now on are new, also those made while the watch is
    // still starting on the worker.
    startedAt = now()
    let events = self.events
    let handler: @MainActor @Sendable ([FolderEvent]) -> Void = { [weak self] found in
      self?.handle(found, generation: current)
    }
    worker.run(
      { events.watch(target, onEvents: handler) },
      then: { [weak self] watch in
        guard let self, current == self.generation else {
          watch?.cancel()
          return
        }
        self.starting = nil
        guard let watch else { return }
        self.watch = watch
        self.folder = target
      })
  }

  public func stop() {
    generation += 1
    watch?.cancel()
    watch = nil
    folder = nil
    starting = nil
  }

  /// One step of the file work done on the worker.
  private enum Check: Sendable {
    case file(URL)
    case wholeFolder
  }

  private func handle(_ events: [FolderEvent], generation current: Int) {
    guard current == generation, let folder else { return }
    let checks = events.compactMap { event -> Check? in
      switch event {
      case .changed(let url):
        // A path check only: no file access.
        url.deletingLastPathComponent().standardizedFileURL.path == folder.path
          ? .file(url) : nil
      case .rescan: .wholeFolder
      }
    }
    guard !checks.isEmpty else { return }
    let fileSystem = self.fileSystem
    worker.run(
      {
        var found: [(URL, ScreenshotFileInfo)] = []
        for check in checks {
          let urls: [URL] =
            switch check {
            case .file(let url): [url]
            case .wholeFolder: fileSystem.contents(of: folder) ?? []
            }
          for url in urls {
            if let info = fileSystem.info(at: url) { found.append((url, info)) }
          }
        }
        return found
      },
      then: { [weak self] found in
        guard let self, current == self.generation else { return }
        for (url, info) in found { self.decide(url, info) }
      })
  }

  private func decide(_ url: URL, _ info: ScreenshotFileInfo) {
    guard info.isRegularFile, !info.isHidden, info.isScreenCapture,
      info.createdAt >= startedAt.addingTimeInterval(-Self.clockSlack),
      !reported.contains(info.identity)
    else { return }
    reported.insert(info.identity)
    sink.didFindScreenshot(Screenshot(url: url, identity: info.identity))
  }

  /// File times are kept to the second on some volumes, so a screenshot
  /// taken in the same second as `start(in:)` can look a little older.
  static let clockSlack: TimeInterval = 1
}
