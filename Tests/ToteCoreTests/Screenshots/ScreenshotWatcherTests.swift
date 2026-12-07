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
  let settings = FakeScreenshotSettings()
  let sink = RecordingScreenshotSink()

  /// Held by the suite: the watcher's event handler holds it weakly, so a
  /// watcher nobody keeps stops reacting.
  let watcher: ScreenshotWatcher

  init() {
    fileSystem.folders = [Self.desktop, Self.shots]
    let start = start
    watcher = ScreenshotWatcher(
      settings: settings, fileSystem: fileSystem, events: events, sink: sink,
      home: URL(fileURLWithPath: "/Users/test", isDirectory: true), now: { start })
  }

  private var later: Date { start.addingTimeInterval(5) }

  @Test func watchesTheDesktopWhenNoLocationIsSet() {
    watcher.start()

    #expect(events.activeFolders == [Self.desktop])
    #expect(watcher.folder?.path == Self.desktop)
  }

  @Test func watchesTheConfiguredLocation() {
    settings.location = "~/Pictures/Screenshots"
    watcher.start()

    #expect(events.activeFolders == [Self.shots])
  }

  @Test func startingTwiceWatchesOnce() {
    watcher.start()
    watcher.start()

    #expect(events.watchedFolders == [Self.desktop])
  }

  @Test func aScreenshotSavedAfterStartIsFoundOnce() {
    watcher.start()
    let path = Self.desktop + "/Screenshot 2026-12-07 at 01.00.00.png"
    let identity = fileSystem.add(path, createdAt: later)

    events.changed(path)
    events.changed(path)

    #expect(sink.found == [Screenshot(url: URL(fileURLWithPath: path), identity: identity)])
  }

  @Test func theHiddenTempFileIsIgnoredAndTheFinalRenameIsFound() {
    watcher.start()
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
    watcher.start()
    let path = Self.desktop + "/Screenshot hidden by flag.png"
    fileSystem.add(path, createdAt: later, hidden: true)

    events.changed(path)

    #expect(sink.found.isEmpty)
  }

  @Test func detectionIsByTheScreenCaptureMarkNotTheName() {
    watcher.start()
    let namedLikeOne = Self.desktop + "/Screenshot 2026-12-07 at 01.00.00.png"
    let renamedByUser = Self.desktop + "/bug in login form.png"
    fileSystem.add(namedLikeOne, createdAt: later, marked: false)
    fileSystem.add(renamedByUser, createdAt: later, marked: true)

    events.changed(namedLikeOne, renamedByUser)

    #expect(sink.paths == [renamedByUser])
  }

  @Test func aMarkThatArrivesAfterTheFileIsStillFound() {
    watcher.start()
    let path = Self.desktop + "/Screenshot.png"
    fileSystem.add(path, createdAt: later, marked: false)
    events.changed(path)
    #expect(sink.found.isEmpty)

    fileSystem.files[path]?.isScreenCapture = true
    events.changed(path)

    #expect(sink.paths == [path])
  }

  @Test func screenshotsTakenBeforeStartAreIgnoredEvenWhenMovedIn() {
    watcher.start()
    let old = Self.desktop + "/Screenshot 2025.png"
    fileSystem.add(old, createdAt: start.addingTimeInterval(-60))

    events.changed(old)

    #expect(sink.found.isEmpty)
  }

  @Test func aScreenshotTakenInTheStartSecondIsFound() {
    watcher.start()
    let path = Self.desktop + "/Screenshot.png"
    fileSystem.add(path, createdAt: start)

    events.changed(path)

    #expect(sink.paths == [path])
  }

  @Test func renamingAFoundScreenshotDoesNotFindItAgain() {
    watcher.start()
    let first = Self.desktop + "/Screenshot.png"
    let renamed = Self.desktop + "/login bug.png"
    fileSystem.add(first, createdAt: later)
    events.changed(first)

    fileSystem.rename(first, to: renamed)
    events.changed(first, renamed)

    #expect(sink.paths == [first])
  }

  @Test func filesInSubfoldersAreIgnored() {
    watcher.start()
    let nested = Self.desktop + "/Project/Screenshot.png"
    fileSystem.add(nested, createdAt: later)

    events.changed(nested)

    #expect(sink.found.isEmpty)
  }

  @Test func foldersAndVanishedFilesAreIgnored() {
    watcher.start()
    let folder = Self.desktop + "/Screenshot folder"
    fileSystem.add(folder, createdAt: later, regular: false)

    events.changed(folder, Self.desktop + "/gone.png")

    #expect(sink.found.isEmpty)
  }

  @Test func aRescanChecksEveryFileInTheFolderAndFindsNothingTwice() {
    watcher.start()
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
    watcher.start()
    fileSystem.add(Self.desktop + "/Screenshot.png", createdAt: later)
    fileSystem.listable = false

    events.send([.rescan])

    #expect(sink.found.isEmpty)
  }

  @Test func stopEndsTheWatchAndLateEventsAreIgnored() {
    watcher.start()
    let path = Self.desktop + "/Screenshot.png"
    fileSystem.add(path, createdAt: later)

    watcher.stop()
    events.changed(path)

    #expect(events.activeFolders.isEmpty)
    #expect(watcher.folder == nil)
    #expect(sink.found.isEmpty)
  }

  @Test func refreshMovesTheWatchWhenTheLocationChanged() {
    watcher.start()
    settings.location = Self.shots

    watcher.refreshLocation()

    #expect(events.activeFolders == [Self.shots])
    #expect(watcher.folder?.path == Self.shots)
    let path = Self.desktop + "/Screenshot.png"
    fileSystem.add(path, createdAt: later)
    events.changed(path)
    #expect(sink.found.isEmpty)
  }

  @Test func refreshKeepsTheWatchWhenTheLocationIsTheSame() {
    watcher.start()

    watcher.refreshLocation()

    #expect(events.watchedFolders == [Self.desktop])
  }

  @Test func refreshDoesNotStartAStoppedWatcher() {
    watcher.refreshLocation()

    #expect(events.watchedFolders.isEmpty)
  }

  @Test func aFolderThatCannotBeWatchedLeavesTheWatcherIdle() {
    events.refuses = true
    watcher.start()

    #expect(watcher.folder == nil)
  }
}
