import Foundation
import Testing

@testable import ToteCore

/// The screenshot folder watcher, over a fake file system and fake folder
/// events. No test reads a real folder or takes a screenshot.
@MainActor @Suite struct ScreenshotWatcherTests {
  static let desktop = "/Users/test/Desktop"
  static let shots = "/Users/test/Pictures/Screenshots"
  let start = Date(timeIntervalSince1970: 1_800_000_000)

  let fileSystem = FakeFileSystem()
  let events = FakeFolderEvents()
  let sink = RecordingScreenshotSink()

  /// Held by the suite: the watcher's event handler holds it weakly, so a
  /// watcher nobody keeps stops reacting.
  let watcher: ScreenshotWatcher

  init() {
    let start = start
    watcher = ScreenshotWatcher(
      fileSystem: fileSystem, events: events, sink: sink, worker: ImmediateWorker(),
      now: { start })
  }

  private static func url(_ path: String) -> URL { URL(fileURLWithPath: path, isDirectory: true) }

  private var later: Date { start.addingTimeInterval(5) }

  @Test func watchesTheFolderItIsGiven() {
    watcher.start(in: Self.url(Self.shots))

    #expect(events.activeFolders == [Self.shots])
    #expect(watcher.folder?.path == Self.shots)
  }

  @Test func startingTwiceWatchesOnce() {
    watcher.start(in: Self.url(Self.desktop))
    watcher.start(in: Self.url(Self.desktop))

    #expect(events.watchedFolders == [Self.desktop])
  }

  @Test func aScreenshotSavedAfterStartIsFoundOnce() {
    watcher.start(in: Self.url(Self.desktop))
    let path = Self.desktop + "/Screenshot 2026-12-07 at 01.00.00.png"
    let identity = fileSystem.add(path, createdAt: later)

    events.changed(path)
    events.changed(path)

    #expect(sink.found == [Screenshot(url: URL(fileURLWithPath: path), identity: identity)])
  }

  @Test func theHiddenTempFileIsIgnoredAndTheFinalRenameIsFound() {
    watcher.start(in: Self.url(Self.desktop))
    let temp = Self.desktop + "/.Screenshot 2026-12-07 at 01.00.00.png"
    let final = Self.desktop + "/Screenshot 2026-12-07 at 01.00.00.png"
    fileSystem.add(temp, createdAt: later)

    events.changed(temp)
    #expect(sink.found.isEmpty)

    fileSystem.rename(temp, to: final)
    events.changed(temp, final)

    #expect(sink.paths == [final])
  }

  @Test func aHiddenFileIsIgnoredWhateverItsName() {
    watcher.start(in: Self.url(Self.desktop))
    let path = Self.desktop + "/Screenshot hidden by flag.png"
    fileSystem.add(path, createdAt: later, hidden: true)

    events.changed(path)

    #expect(sink.found.isEmpty)
  }

  @Test func detectionIsByTheScreenCaptureMarkNotTheName() {
    watcher.start(in: Self.url(Self.desktop))
    let namedLikeOne = Self.desktop + "/Screenshot 2026-12-07 at 01.00.00.png"
    let renamedByUser = Self.desktop + "/bug in login form.png"
    fileSystem.add(namedLikeOne, createdAt: later, marked: false)
    fileSystem.add(renamedByUser, createdAt: later, marked: true)

    events.changed(namedLikeOne, renamedByUser)

    #expect(sink.paths == [renamedByUser])
  }

  @Test func aMarkThatArrivesAfterTheFileIsStillFound() {
    watcher.start(in: Self.url(Self.desktop))
    let path = Self.desktop + "/Screenshot.png"
    fileSystem.add(path, createdAt: later, marked: false)
    events.changed(path)
    #expect(sink.found.isEmpty)

    fileSystem.files[path]?.isScreenCapture = true
    events.changed(path)

    #expect(sink.paths == [path])
  }

  @Test func screenshotsTakenBeforeStartAreIgnoredEvenWhenMovedIn() {
    watcher.start(in: Self.url(Self.desktop))
    let old = Self.desktop + "/Screenshot 2025.png"
    fileSystem.add(old, createdAt: start.addingTimeInterval(-60))

    events.changed(old)

    #expect(sink.found.isEmpty)
  }

  @Test func aScreenshotTakenInTheStartSecondIsFound() {
    watcher.start(in: Self.url(Self.desktop))
    let path = Self.desktop + "/Screenshot.png"
    fileSystem.add(path, createdAt: start)

    events.changed(path)

    #expect(sink.paths == [path])
  }

  @Test func renamingAFoundScreenshotDoesNotFindItAgain() {
    watcher.start(in: Self.url(Self.desktop))
    let first = Self.desktop + "/Screenshot.png"
    let renamed = Self.desktop + "/login bug.png"
    fileSystem.add(first, createdAt: later)
    events.changed(first)

    fileSystem.rename(first, to: renamed)
    events.changed(first, renamed)

    #expect(sink.paths == [first])
  }

  @Test func filesInSubfoldersAreIgnored() {
    watcher.start(in: Self.url(Self.desktop))
    let nested = Self.desktop + "/Project/Screenshot.png"
    fileSystem.add(nested, createdAt: later)

    events.changed(nested)

    #expect(sink.found.isEmpty)
  }

  @Test func foldersAndVanishedFilesAreIgnored() {
    watcher.start(in: Self.url(Self.desktop))
    let folder = Self.desktop + "/Screenshot folder"
    fileSystem.add(folder, createdAt: later, regular: false)

    events.changed(folder, Self.desktop + "/gone.png")

    #expect(sink.found.isEmpty)
  }

  @Test func aRescanChecksEveryFileInTheFolderAndFindsNothingTwice() {
    watcher.start(in: Self.url(Self.desktop))
    let seen = Self.desktop + "/Screenshot 1.png"
    let missed = Self.desktop + "/Screenshot 2.png"
    let notOne = Self.desktop + "/notes.txt"
    fileSystem.add(seen, createdAt: later)
    events.changed(seen)
    fileSystem.add(missed, createdAt: later)
    fileSystem.add(notOne, createdAt: later, marked: false)

    events.send([.rescan])

    #expect(sink.paths == [seen, missed])
  }

  @Test func aRescanOfAFolderThatCannotBeListedFindsNothing() {
    watcher.start(in: Self.url(Self.desktop))
    fileSystem.add(Self.desktop + "/Screenshot.png", createdAt: later)
    fileSystem.listable = false

    events.send([.rescan])

    #expect(sink.found.isEmpty)
  }

  @Test func stopEndsTheWatchAndLateEventsAreIgnored() {
    watcher.start(in: Self.url(Self.desktop))
    let path = Self.desktop + "/Screenshot.png"
    fileSystem.add(path, createdAt: later)

    watcher.stop()
    events.changed(path)

    #expect(events.activeFolders.isEmpty)
    #expect(watcher.folder == nil)
    #expect(sink.found.isEmpty)
  }

  /// The pipeline moves the watch by stop and start (R11's gate).
  @Test func aMovedWatchIgnoresTheOldFolder() {
    watcher.start(in: Self.url(Self.desktop))
    watcher.stop()
    watcher.start(in: Self.url(Self.shots))

    #expect(events.activeFolders == [Self.shots])
    let path = Self.desktop + "/Screenshot.png"
    fileSystem.add(path, createdAt: later)
    events.changed(path)
    #expect(sink.found.isEmpty)
  }

  @Test func aFolderThatCannotBeWatchedLeavesTheWatcherIdle() {
    events.refuses = true
    watcher.start(in: Self.url(Self.desktop))

    #expect(watcher.folder == nil)
  }

  // MARK: the worker (B2)

  /// A file check still on the worker when the watcher stops: its answer is
  /// dropped, so nothing is reported after a stop.
  @Test func aFileCheckThatEndsAfterStopReportsNothing() {
    let worker = HeldWorker()
    let held = ScreenshotWatcher(
      fileSystem: fileSystem, events: events, sink: sink, worker: worker, now: { [start] in start })
    held.start(in: Self.url(Self.desktop))
    worker.runAll()
    let path = Self.desktop + "/Screenshot.png"
    fileSystem.add(path, createdAt: later)
    events.changed(path)

    held.stop()
    worker.runAll()

    #expect(sink.found.isEmpty)
  }

  /// The watch start and the file check wait for the worker: nothing
  /// touches the volume on the main actor.
  @Test func theWatchStartAndTheFileCheckWaitForTheWorker() {
    let worker = HeldWorker()
    let held = ScreenshotWatcher(
      fileSystem: fileSystem, events: events, sink: sink, worker: worker, now: { [start] in start })
    held.start(in: Self.url(Self.desktop))
    #expect(events.watches.isEmpty)
    #expect(held.folder == nil)
    held.start(in: Self.url(Self.desktop))  // still starting: no second watch
    worker.runAll()
    #expect(events.watchedFolders == [Self.desktop])
    #expect(held.folder?.path == Self.desktop)

    let path = Self.desktop + "/Screenshot.png"
    fileSystem.add(path, createdAt: later)
    events.changed(path)
    #expect(fileSystem.calls == 0)
    worker.runAll()
    #expect(fileSystem.calls == 1)
    #expect(sink.paths == [path])
  }
}
