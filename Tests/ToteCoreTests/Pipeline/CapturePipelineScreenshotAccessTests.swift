import Foundation
import Testing

@testable import ToteCore

/// Screenshot history on by default, the folder read at the first settings
/// so the macOS prompt shows at start, and the access state in status (R11,
/// questions.md Q10 and Q11). Fake folder probe: no test reads a real folder
/// or shows a real prompt.
@MainActor @Suite struct CapturePipelineScreenshotAccessTests {
  typealias P = ToteProtocol
  static let desktop = PipelineRig.desktop

  private func access(_ rig: PipelineRig) -> P.ScreenshotAccess? {
    rig.pipeline.status(
      permissions: P.Permissions(accessibility: .granted, screenRecording: .granted)
    )
    .screenshotAccess
  }

  private func storedScreenshots(_ rig: PipelineRig) throws -> [Clip] {
    try rig.store.recentClips(limit: 100).filter(\.isScreenshot)
  }

  // MARK: on by default (Q10)

  @Test func theHelpersDefaultsTurnItOn() throws {
    let rig = try PipelineRig.inMemory(screenshots: true)

    rig.pipeline.apply(.defaults)

    #expect(P.Settings.defaults.screenshotHistory == true)
    #expect(rig.shotEvents.activeFolders == [Self.desktop])
  }

  /// A host that leaves the field out gets the default: on.
  @Test func anAbsentSettingTurnsItOn() throws {
    let rig = try PipelineRig.inMemory(screenshots: true)

    rig.pipeline.apply(rig.settings { $0.screenshotHistory = nil })

    #expect(rig.shotProbe.reads == [Self.desktop])
    #expect(rig.shotEvents.activeFolders == [Self.desktop])
  }

  // MARK: asked at start

  /// Nothing is read before the host's first settings (W1): the host may
  /// have saved history off.
  @Test func nothingIsReadBeforeTheFirstSettings() throws {
    let rig = try PipelineRig.inMemory(screenshots: true)

    rig.sweepTicker.fire()

    #expect(rig.shotProbe.reads.isEmpty)
    #expect(rig.shotSettings.reads == 0)
    #expect(access(rig) == P.ScreenshotAccess(state: .notNeeded))
  }

  /// The first settings read the folder at once, before any screenshot, so
  /// the macOS prompt comes at start and not later.
  @Test func theFirstSettingsReadTheFolderAtOnce() throws {
    let rig = try PipelineRig.inMemory(screenshots: true)

    rig.pipeline.apply(rig.settings())

    #expect(rig.shotProbe.reads == [Self.desktop])
    #expect(rig.shotFiles.anyRead == false)
    #expect(access(rig) == P.ScreenshotAccess(state: .granted, folder: Self.desktop))
  }

  /// The read can wait while the macOS prompt is open. It runs on its own
  /// worker, so copies are still stored meanwhile.
  @Test func copiesAreStoredWhileThePromptIsOpen() throws {
    let accessWorker = HeldWorker()
    let rig = try PipelineRig.inMemory(screenshots: true, accessWorker: accessWorker)
    rig.pipeline.apply(rig.settings())

    #expect(access(rig) == P.ScreenshotAccess(state: .notAsked, folder: Self.desktop))
    #expect(rig.shotEvents.activeFolders.isEmpty)
    rig.copyText("hello")
    rig.poll()
    #expect(try rig.storedTexts() == ["hello"])

    accessWorker.runAll()
    #expect(access(rig) == P.ScreenshotAccess(state: .granted, folder: Self.desktop))
    #expect(rig.shotEvents.activeFolders == [Self.desktop])
  }

  /// One read at a time: settings sent again while the prompt is open do
  /// not ask again.
  @Test func settingsAgainWhileThePromptIsOpenDoNotAskAgain() throws {
    let accessWorker = HeldWorker()
    let rig = try PipelineRig.inMemory(screenshots: true, accessWorker: accessWorker)
    rig.pipeline.apply(rig.settings())
    rig.pipeline.apply(rig.settings())
    rig.sweepTicker.fire()

    #expect(accessWorker.count == 1)
  }

  @Test func offReadsNothingAndReportsNotNeeded() throws {
    let rig = try PipelineRig.inMemory(screenshots: true)

    rig.pipeline.apply(rig.settings { $0.screenshotHistory = false })

    #expect(rig.shotProbe.reads.isEmpty)
    #expect(access(rig) == P.ScreenshotAccess(state: .notNeeded))
  }

  @Test func withoutScreenshotPartsStatusHasNoScreenshotAccess() throws {
    let rig = try PipelineRig.inMemory(screenshots: false)
    rig.pipeline.apply(rig.settings())

    #expect(access(rig) == nil)
  }

  // MARK: denied (Q11)

  @Test func deniedIsReportedAndNothingIsWatchedOrRead() throws {
    let rig = try PipelineRig.inMemory(screenshots: true)
    rig.shotProbe.answer(Self.desktop, .denied)
    let changesBefore = rig.changes

    rig.pipeline.apply(rig.settings())
    rig.takeScreenshot("Screenshot 1.png")

    #expect(access(rig) == P.ScreenshotAccess(state: .denied, folder: Self.desktop))
    #expect(rig.shotEvents.activeFolders.isEmpty)
    #expect(rig.shotFiles.anyRead == false)
    #expect(try storedScreenshots(rig).isEmpty)
    // The host hears of it now, not at the next status refresh.
    #expect(rig.changes > changesBefore)
  }

  /// The answer comes later than the settings (the prompt was open): the
  /// host still hears of it at once, not at the next status refresh.
  @Test func theAnswerSendsAFreshStatus() throws {
    let accessWorker = HeldWorker()
    let rig = try PipelineRig.inMemory(screenshots: true, accessWorker: accessWorker)
    rig.shotProbe.answer(Self.desktop, .denied)
    rig.pipeline.apply(rig.settings())
    let changesBefore = rig.changes

    accessWorker.runAll()

    #expect(rig.changes == changesBefore + 1)
  }

  /// No nagging: while denied, the minute's folder check never reads.
  @Test func whileDeniedTheFolderCheckDoesNotAskAgain() throws {
    let rig = try PipelineRig.inMemory(screenshots: true)
    rig.shotProbe.answer(Self.desktop, .denied)
    rig.pipeline.apply(rig.settings())

    for _ in 0..<5 { rig.sweepTicker.fire() }

    #expect(rig.shotProbe.reads == [Self.desktop])
  }

  /// A later grant clears the denied state: the host sends settings again
  /// (or turns history off and on), the folder is read once more, and new
  /// screenshots are stored.
  @Test func aLaterGrantClearsTheDeniedState() throws {
    let rig = try PipelineRig.inMemory(screenshots: true)
    rig.shotProbe.answer(Self.desktop, .denied)
    rig.pipeline.apply(rig.settings())

    rig.shotProbe.answer(Self.desktop, .readable)
    rig.pipeline.apply(rig.settings())
    rig.takeScreenshot("Screenshot 1.png")

    #expect(rig.shotProbe.reads == [Self.desktop, Self.desktop])
    #expect(access(rig) == P.ScreenshotAccess(state: .granted, folder: Self.desktop))
    #expect(try storedScreenshots(rig).count == 1)
  }

  @Test func offAndOnAgainAsksAgain() throws {
    let rig = try PipelineRig.inMemory(screenshots: true)
    rig.shotProbe.answer(Self.desktop, .denied)
    rig.pipeline.apply(rig.settings())

    rig.pipeline.apply(rig.settings { $0.screenshotHistory = false })
    #expect(access(rig) == P.ScreenshotAccess(state: .notNeeded))
    rig.pipeline.apply(rig.settings())

    #expect(rig.shotProbe.reads.count == 2)
  }

  /// Taken back in System Settings while on: the next screenshot cannot be
  /// read, the folder is read again, and status turns denied.
  @Test func aGrantTakenBackShowsAsDenied() throws {
    let rig = try PipelineRig.inMemory(screenshots: true)
    rig.pipeline.apply(rig.settings())

    rig.shotProbe.answer(Self.desktop, .denied)
    let path = Self.desktop + "/Screenshot 1.png"
    rig.shotFolders.add(path, createdAt: PipelineRig.shotStart.addingTimeInterval(5))
    rig.shotFiles.set(path, nil)
    rig.shotEvents.changed(path)

    #expect(access(rig) == P.ScreenshotAccess(state: .denied, folder: Self.desktop))
    #expect(rig.shotEvents.activeFolders.isEmpty)
  }

  // MARK: the folder moves

  /// A new folder needs its own answer.
  @Test func aMovedFolderIsAskedForAgain() throws {
    let rig = try PipelineRig.inMemory(screenshots: true)
    rig.shotFolders.folders.insert("/Users/test/Documents/Shots")
    rig.pipeline.apply(rig.settings())

    rig.shotProbe.answer("/Users/test/Documents/Shots", .denied)
    rig.shotSettings.location = "/Users/test/Documents/Shots"
    rig.sweepTicker.fire()

    #expect(rig.shotProbe.reads == [Self.desktop, "/Users/test/Documents/Shots"])
    #expect(
      access(rig) == P.ScreenshotAccess(state: .denied, folder: "/Users/test/Documents/Shots"))
    #expect(rig.shotEvents.activeFolders.isEmpty)
  }

  // MARK: pause

  /// Pause skips screenshots; it does not change the access question.
  @Test func pauseStillSkipsScreenshots() throws {
    let rig = try PipelineRig.inMemory(screenshots: true)
    rig.pipeline.apply(rig.settings { $0.paused = true })

    rig.takeScreenshot("Screenshot 1.png")

    #expect(rig.shotProbe.reads == [Self.desktop])
    #expect(rig.shotFiles.anyRead == false)
    #expect(try storedScreenshots(rig).isEmpty)
  }
}
