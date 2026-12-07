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
    // Finding the folder is the first job on the access worker; the read
    // (the prompt) is the next.
    #expect(access(rig) == P.ScreenshotAccess(state: .notAsked))
    accessWorker.runAll()

    #expect(access(rig) == P.ScreenshotAccess(state: .notAsked, folder: Self.desktop))
    #expect(rig.shotEvents.activeFolders.isEmpty)
    rig.copyText("hello")
    rig.poll()
    #expect(try rig.storedTexts() == ["hello"])

    accessWorker.runAll()
    #expect(access(rig) == P.ScreenshotAccess(state: .granted, folder: Self.desktop))
    // The watch itself starts on the access worker too (B2).
    #expect(rig.shotEvents.watches.isEmpty)
    accessWorker.runAll()
    #expect(rig.shotEvents.activeFolders == [Self.desktop])
  }

  /// One read at a time: settings sent again while the prompt is open do
  /// not ask again.
  @Test func settingsAgainWhileThePromptIsOpenDoNotAskAgain() throws {
    let accessWorker = HeldWorker()
    let rig = try PipelineRig.inMemory(screenshots: true, accessWorker: accessWorker)
    rig.pipeline.apply(rig.settings())
    accessWorker.runAll()  // the folder is found; the read now waits
    #expect(accessWorker.count == 1)

    rig.pipeline.apply(rig.settings())
    accessWorker.runLast()  // the folder is found again: no second read
    rig.sweepTicker.fire()
    accessWorker.runLast()  // the minute check: no second read

    #expect(accessWorker.count == 1)
    accessWorker.runAll()
    #expect(rig.shotProbe.reads == [Self.desktop])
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
    accessWorker.runAll()  // the folder is found; the read waits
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
    rig.captureClock.elapsed += ScreenshotAccessGate.deniedRetryInterval
    rig.pipeline.apply(rig.settings())
    rig.takeScreenshot("Screenshot 1.png")

    #expect(rig.shotProbe.reads == [Self.desktop, Self.desktop])
    #expect(access(rig) == P.ScreenshotAccess(state: .granted, folder: Self.desktop))
    #expect(try storedScreenshots(rig).count == 1)
  }

  /// Prompt-loop guard (review round 1): if macOS did not keep the user's
  /// "Don't Allow", each settings.set would show the prompt again. While
  /// denied, settings sent again read at most once every 10 minutes.
  @Test func settingsSentAgainSoonAfterADenialDoNotReadAgain() throws {
    let rig = try PipelineRig.inMemory(screenshots: true)
    rig.shotProbe.answer(Self.desktop, .denied)
    rig.pipeline.apply(rig.settings())

    for _ in 0..<5 {
      rig.captureClock.elapsed += .seconds(60)
      rig.pipeline.apply(rig.settings())
    }
    #expect(rig.shotProbe.reads == [Self.desktop])

    rig.captureClock.elapsed += .seconds(300)
    rig.pipeline.apply(rig.settings())
    #expect(rig.shotProbe.reads == [Self.desktop, Self.desktop])
  }

  // MARK: finding the folder off the main thread (review round 1)

  /// The location setting and the folder `stat` are read on the access
  /// worker, never on the main actor: a hung network volume must not
  /// freeze the shelf or the protocol.
  @Test func theFolderIsFoundOnTheAccessWorker() throws {
    let accessWorker = HeldWorker()
    let rig = try PipelineRig.inMemory(screenshots: true, accessWorker: accessWorker)
    rig.addShotFolder("/Volumes/Share/Shots")
    rig.shotSettings.location = "/Volumes/Share/Shots"

    rig.pipeline.apply(rig.settings())
    rig.sweepTicker.fire()
    #expect(rig.shotSettings.reads == 0)
    #expect(rig.shotProbe.lookups == 0)
    #expect(rig.shotFolders.calls == 0)

    accessWorker.drain()
    #expect(rig.shotSettings.reads == 1)
    #expect(rig.shotProbe.lookups == 1)
    #expect(rig.shotEvents.activeFolders == ["/Volumes/Share/Shots"])
  }

  /// A minute check while the folder is still being found (a hung volume)
  /// adds no second lookup: jobs do not pile up behind the hung one.
  @Test func aHungLookupIsNotQueuedAgainEveryMinute() throws {
    let accessWorker = HeldWorker()
    let rig = try PipelineRig.inMemory(screenshots: true, accessWorker: accessWorker)
    rig.pipeline.apply(rig.settings())

    for _ in 0..<5 { rig.sweepTicker.fire() }

    #expect(accessWorker.count == 1)
  }

  /// History turned off while the folder is still being found: the late
  /// answer is dropped, nothing is read and status stays notNeeded.
  @Test func aLookupThatEndsAfterOffIsDropped() throws {
    let accessWorker = HeldWorker()
    let rig = try PipelineRig.inMemory(screenshots: true, accessWorker: accessWorker)
    rig.pipeline.apply(rig.settings())
    rig.pipeline.apply(rig.settings { $0.screenshotHistory = false })

    accessWorker.runAll()
    accessWorker.runAll()

    #expect(rig.shotProbe.reads.isEmpty)
    #expect(rig.shotEvents.watches.isEmpty)
    #expect(access(rig) == P.ScreenshotAccess(state: .notNeeded))
  }

  /// With the real queue and a lookup that hangs: the main actor stays free
  /// (settings answered, copies stored), and the watch starts once the
  /// volume answers. The waits are count signals with no clock (ENV-4,
  /// ENV-5); the test's 1-minute time limit is the hang limit.
  @Test(.timeLimit(.minutes(1))) func aHungVolumeDoesNotBlockTheMainThread() async throws {
    let rig = try PipelineRig.inMemory(
      screenshots: true, accessWorker: SerialQueueWorker(label: "tote.test.screenshot-access"))
    rig.addShotFolder("/Volumes/Hung/Shots")
    rig.shotSettings.location = "/Volumes/Hung/Shots"
    rig.shotProbe.hold()

    rig.pipeline.apply(rig.settings())
    rig.copyText("still works")
    rig.poll()
    #expect(try rig.storedTexts() == ["still works"])
    await rig.shotProbe.lookupSignal.wait(until: 1)
    #expect(rig.shotProbe.lookups == 1)
    #expect(rig.shotEvents.activeFolders.isEmpty)

    rig.shotProbe.release()
    await rig.shotEvents.started.wait(until: 1)
    #expect(rig.shotEvents.activeFolders == ["/Volumes/Hung/Shots"])
    #expect(rig.shotProbe.lookupsOnMain == 0)
    #expect(rig.shotProbe.reads == ["/Volumes/Hung/Shots"])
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

  // MARK: lookups that overlap (B2)

  /// Off and on again while a lookup is still running: the old lookup's
  /// answer is dropped, but it still counts as done. Later minute checks
  /// run, so a moved folder is noticed (R11 review round 2, finding 1).
  @Test func offAndOnDuringALookupStillNoticesAMovedFolderLater() throws {
    let accessWorker = HeldWorker()
    let rig = try PipelineRig.inMemory(screenshots: true, accessWorker: accessWorker)
    rig.pipeline.apply(rig.settings())  // a lookup waits on the worker
    rig.pipeline.apply(rig.settings { $0.screenshotHistory = false })
    rig.pipeline.apply(rig.settings())
    accessWorker.drain()
    #expect(rig.shotEvents.activeFolders == [Self.desktop])

    rig.addShotFolder("/Users/test/Shots")
    rig.shotSettings.location = "/Users/test/Shots"
    rig.sweepTicker.fire()
    accessWorker.drain()

    #expect(rig.shotProbe.reads.last == "/Users/test/Shots")
    #expect(rig.shotEvents.activeFolders == ["/Users/test/Shots"])
  }

  /// Settings sent again and again while a lookup is stuck (a hung volume)
  /// add no job: they are folded into one lookup after it (finding 3).
  @Test func settingsWhileALookupIsStuckAreFoldedIntoOne() throws {
    let accessWorker = HeldWorker()
    let rig = try PipelineRig.inMemory(screenshots: true, accessWorker: accessWorker)
    rig.pipeline.apply(rig.settings())

    for _ in 0..<5 { rig.pipeline.apply(rig.settings()) }

    #expect(accessWorker.count == 1)
    accessWorker.drain()
    #expect(rig.shotProbe.reads == [Self.desktop])
    #expect(rig.shotEvents.activeFolders == [Self.desktop])
  }

  /// Folded, not dropped: settings that came while a minute check's lookup
  /// ran still get their own lookup after it, so a later grant is noticed.
  @Test func settingsDuringAMinuteCheckStillGetALookup() throws {
    let accessWorker = HeldWorker()
    let rig = try PipelineRig.inMemory(screenshots: true, accessWorker: accessWorker)
    rig.shotProbe.answer(Self.desktop, .denied)
    rig.pipeline.apply(rig.settings())
    accessWorker.drain()
    rig.captureClock.elapsed += ScreenshotAccessGate.deniedRetryInterval
    rig.shotProbe.answer(Self.desktop, .readable)

    rig.sweepTicker.fire()  // the minute check's lookup waits
    rig.pipeline.apply(rig.settings())
    #expect(accessWorker.count == 1)
    accessWorker.drain()

    #expect(rig.shotProbe.reads == [Self.desktop, Self.desktop])
    #expect(access(rig) == P.ScreenshotAccess(state: .granted, folder: Self.desktop))
  }

  // MARK: the watch and file checks off the main thread (B2)

  /// After the grant, the watch (which resolves the folder's real path) is
  /// started on the access worker, and each folder event's file check runs
  /// there too. Nothing touches the volume on the main actor.
  @Test func theWatchAndEachFileCheckRunOnTheAccessWorker() throws {
    let accessWorker = HeldWorker()
    let rig = try PipelineRig.inMemory(screenshots: true, accessWorker: accessWorker)
    rig.pipeline.apply(rig.settings())
    accessWorker.runAll()  // the lookup
    accessWorker.runAll()  // the access read: granted
    #expect(rig.shotEvents.watches.isEmpty)
    accessWorker.runAll()  // the watch
    #expect(rig.shotEvents.activeFolders == [Self.desktop])

    let callsBefore = rig.shotFolders.calls
    rig.takeScreenshot("Screenshot 1.png")
    rig.shotEvents.send([.rescan])
    #expect(rig.shotFolders.calls == callsBefore)
    #expect(try storedScreenshots(rig).isEmpty)

    accessWorker.drain()
    #expect(rig.shotFolders.calls > callsBefore)
    #expect(try storedScreenshots(rig).count == 1)
  }

  /// History turned off while the watch is still starting on the worker:
  /// the watch that comes back is cancelled at once, not kept running.
  @Test func aWatchThatStartsAfterOffIsCancelled() throws {
    let accessWorker = HeldWorker()
    let rig = try PipelineRig.inMemory(screenshots: true, accessWorker: accessWorker)
    rig.pipeline.apply(rig.settings())
    accessWorker.runAll()
    accessWorker.runAll()  // granted; the watch job waits

    rig.pipeline.apply(rig.settings { $0.screenshotHistory = false })
    accessWorker.drain()

    #expect(rig.shotEvents.watches.count == 1)
    #expect(rig.shotEvents.activeFolders.isEmpty)
  }

  /// With the real queue and a volume that stops answering after the
  /// grant: while the watch start and then a file check hang, the main
  /// actor stays free (copies are stored), and nothing ran on the main
  /// thread. Count signals, no clock (ENV-4, ENV-5); the 1-minute time
  /// limit is the hang limit.
  @Test(.timeLimit(.minutes(1)))
  func aVolumeThatHangsAfterTheGrantNeverBlocksTheMainThread() async throws {
    let accessWorker = SerialQueueWorker(label: "tote.test.screenshot-access")
    let rig = try PipelineRig.inMemory(screenshots: true, accessWorker: accessWorker)
    rig.shotEvents.hold.hold()

    rig.pipeline.apply(rig.settings())
    await rig.shotEvents.hold.calls.wait(until: 1)
    rig.copyText("while the watch hangs")
    rig.poll()
    #expect(try rig.storedTexts() == ["while the watch hangs"])
    #expect(rig.shotEvents.watches.isEmpty)
    rig.shotEvents.hold.release()
    await rig.shotEvents.started.wait(until: 1)

    rig.shotFolders.hold.hold()
    let path = Self.desktop + "/Screenshot 1.png"
    rig.shotFolders.add(path, createdAt: PipelineRig.shotStart.addingTimeInterval(5))
    rig.shotFiles.set(path, Data([0x89, 0x50]))
    // The watch's answer reaches the main actor before a later job's
    // answer (one serial queue, answers in order on the main queue).
    await withCheckedContinuation { done in
      accessWorker.run({ () }, then: { _ in done.resume() })
    }
    rig.shotEvents.changed(path)
    await rig.shotFolders.hold.calls.wait(until: 1)
    rig.copyText("while the file check hangs")
    rig.poll()
    #expect(try rig.storedTexts().contains("while the file check hangs"))
    #expect(try storedScreenshots(rig).isEmpty)
    rig.shotFolders.hold.release()
    await rig.shotFiles.contentSignal.wait(until: 1)

    #expect(try storedScreenshots(rig).count == 1)
    #expect(rig.shotEvents.hold.mainThreadCalls == 0)
    #expect(rig.shotFolders.hold.mainThreadCalls == 0)
  }

  // MARK: the folder moves

  /// A new folder needs its own answer.
  @Test func aMovedFolderIsAskedForAgain() throws {
    let rig = try PipelineRig.inMemory(screenshots: true)
    rig.addShotFolder("/Users/test/Documents/Shots")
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
