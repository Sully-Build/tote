import Foundation
import Testing

@testable import ToteCore

/// Screenshot history in the pipeline (W2; S14's "Adapter for W1" steps 3 to
/// 5). Fake folder, fake events, fake file reads: no test reads a real
/// folder, the Desktop, or the screen.
@MainActor @Suite struct CapturePipelineScreenshotTests {
  typealias P = ToteProtocol

  private func on(_ rig: PipelineRig, _ change: (inout P.Settings) -> Void = { _ in })
    -> P.Settings
  {
    rig.settings {
      $0.screenshotHistory = true
      change(&$0)
    }
  }

  private func storedScreenshots(_ rig: PipelineRig) throws -> [Clip] {
    try rig.store.recentClips(limit: 100).filter(\.isScreenshot)
  }

  // MARK: off (questions.md Q10)

  /// Off by default: the screenshot folder is often the Desktop, and the
  /// first read of it shows a macOS prompt. Off means not one call.
  @Test(arguments: [false, nil] as [Bool?])
  func offNeverTouchesTheScreenshotFolder(_ value: Bool?) throws {
    let rig = try PipelineRig.inMemory(screenshots: true)

    rig.pipeline.apply(rig.settings { $0.screenshotHistory = value })
    rig.sweepTicker.fire()
    rig.pipeline.apply(
      rig.settings {
        $0.screenshotHistory = value
        $0.retention = .days7
      })

    #expect(rig.shotFolders.calls == 0)
    #expect(rig.shotEvents.watches.isEmpty)
    #expect(rig.shotSettings.reads == 0)
    #expect(rig.shotFiles.anyRead == false)
    #expect(rig.sweepTicker.activeIntervals == [.seconds(3600)])
  }

  @Test func theHelpersDefaultSettingsKeepItOff() throws {
    let rig = try PipelineRig.inMemory(screenshots: true)

    rig.pipeline.apply(.defaults)

    #expect(rig.shotFolders.calls == 0)
    #expect(rig.shotEvents.watches.isEmpty)
  }

  // MARK: on

  @Test func onWatchesTheFolderAndStoresANewScreenshot() throws {
    let rig = try PipelineRig.inMemory(screenshots: true)
    rig.pipeline.apply(on(rig))

    #expect(rig.shotEvents.activeFolders == [PipelineRig.desktop])
    let bytes = Data([0x89, 0x50, 0x4E, 0x47, 1, 2, 3])
    rig.takeScreenshot("Screenshot 1.png", bytes: bytes)

    let clip = try #require(try storedScreenshots(rig).first)
    #expect(clip.kind == .image)
    #expect(clip.sourceApp == ScreenshotClip.sourceApp)
    #expect(try rig.store.representations(clipID: clip.id).map(\.type.rawValue) == ["public.png"])
    #expect(rig.lastEvent == .stored(clip.id, isNew: true))
    #expect(rig.pipeline.clipCount == 1)
    #expect(rig.changes >= 1)
  }

  @Test func aNewScreenshotAsksForOCR() throws {
    let ocr = CountingOCRQueue()
    let rig = try PipelineRig.inMemory(ocr: ocr, screenshots: true)
    rig.pipeline.apply(on(rig))

    rig.takeScreenshot("Screenshot 1.png")

    #expect(ocr.drains == 2)
  }

  /// The file is read and stored on the worker, never on the main actor.
  @Test func theFileIsReadOnTheWorker() throws {
    let worker = HeldWorker()
    let rig = try PipelineRig.inMemory(worker: worker, screenshots: true)
    rig.pipeline.apply(on(rig))
    worker.runAll()

    rig.takeScreenshot("Screenshot 1.png")

    #expect(rig.shotFiles.anyRead == false)
    worker.runAll()
    #expect(rig.shotFiles.contentReads == [PipelineRig.desktop + "/Screenshot 1.png"])
    #expect(try storedScreenshots(rig).count == 1)
  }

  @Test func theSameSettingsAgainKeepOneWatch() throws {
    let rig = try PipelineRig.inMemory(screenshots: true)
    rig.pipeline.apply(on(rig))
    rig.pipeline.apply(on(rig))

    #expect(rig.shotEvents.watches.count == 1)
    rig.takeScreenshot("Screenshot 1.png")
    #expect(try storedScreenshots(rig).count == 1)
  }

  @Test func turningItOffStopsTheWatchAndNothingMoreIsRead() throws {
    let rig = try PipelineRig.inMemory(screenshots: true)
    rig.pipeline.apply(on(rig))

    rig.pipeline.apply(rig.settings { $0.screenshotHistory = false })
    rig.takeScreenshot("Screenshot 1.png")

    #expect(rig.shotEvents.activeFolders.isEmpty)
    #expect(rig.shotFiles.anyRead == false)
    #expect(try storedScreenshots(rig).isEmpty)
    #expect(rig.sweepTicker.activeIntervals == [.seconds(3600)])
  }

  /// A screenshot found while on but still waiting on the worker when the
  /// user turns history off is dropped: off means no more reads (review
  /// round 1).
  @Test func aScreenshotStillQueuedWhenHistoryIsTurnedOffIsNotRead() throws {
    let worker = HeldWorker()
    let rig = try PipelineRig.inMemory(worker: worker, screenshots: true)
    rig.pipeline.apply(on(rig))
    worker.runAll()
    rig.takeScreenshot("Screenshot 1.png")

    rig.pipeline.apply(rig.settings { $0.screenshotHistory = false })
    worker.runAll()

    #expect(rig.shotFiles.anyRead == false)
    #expect(try storedScreenshots(rig).isEmpty)
  }

  /// Off and on again before the worker gets to it: the screenshot belongs
  /// to the old "on" and is dropped too.
  @Test func aScreenshotQueuedBeforeOffAndOnAgainIsNotRead() throws {
    let worker = HeldWorker()
    let rig = try PipelineRig.inMemory(worker: worker, screenshots: true)
    rig.pipeline.apply(on(rig))
    worker.runAll()
    rig.takeScreenshot("Screenshot 1.png")

    rig.pipeline.apply(rig.settings { $0.screenshotHistory = false })
    rig.pipeline.apply(on(rig))
    worker.runAll()

    #expect(rig.shotFiles.anyRead == false)
    #expect(try storedScreenshots(rig).isEmpty)
  }

  @Test func turningItOnAgainWatchesAgain() throws {
    let rig = try PipelineRig.inMemory(screenshots: true)
    rig.pipeline.apply(on(rig))
    rig.pipeline.apply(rig.settings { $0.screenshotHistory = false })

    rig.pipeline.apply(on(rig))
    rig.takeScreenshot("Screenshot 2.png")

    #expect(rig.shotEvents.activeFolders == [PipelineRig.desktop])
    #expect(try storedScreenshots(rig).count == 1)
  }

  // MARK: the folder moves

  /// The user can change the folder in the Screenshot app at any time and
  /// nothing tells the helper, so it looks again every minute.
  @Test func aNewScreenshotFolderIsWatchedWithinAMinute() throws {
    let rig = try PipelineRig.inMemory(screenshots: true)
    rig.shotFolders.folders.insert("/Users/test/Shots")
    rig.pipeline.apply(on(rig))
    #expect(rig.sweepTicker.activeIntervals.contains(.seconds(60)))

    rig.shotSettings.location = "/Users/test/Shots"
    rig.sweepTicker.fire()

    #expect(rig.shotEvents.activeFolders == ["/Users/test/Shots"])
    rig.takeScreenshot("Screenshot 1.png", in: "/Users/test/Shots")
    #expect(try storedScreenshots(rig).count == 1)
  }

  /// A folder that cannot be watched now (an unplugged drive was the
  /// fallback, a slow mount) is tried again at the next check.
  @Test func aWatchThatCouldNotStartIsTriedAgain() throws {
    let rig = try PipelineRig.inMemory(screenshots: true)
    rig.shotEvents.refuses = true
    rig.pipeline.apply(on(rig))
    #expect(rig.shotEvents.activeFolders.isEmpty)

    rig.shotEvents.refuses = false
    rig.sweepTicker.fire()

    #expect(rig.shotEvents.activeFolders == [PipelineRig.desktop])
  }

  // MARK: rules (S4)

  @Test func whilePausedAScreenshotIsNeitherReadNorStored() throws {
    let rig = try PipelineRig.inMemory(screenshots: true)
    rig.pipeline.apply(on(rig) { $0.paused = true })

    rig.takeScreenshot("Screenshot 1.png")

    #expect(rig.shotFiles.anyRead == false)
    #expect(try storedScreenshots(rig).isEmpty)
    #expect(rig.lastEvent == .skippedByRules(.paused))
  }

  /// Only the size is read, so a file over the limit never enters memory.
  @Test func aScreenshotOverTheSizeLimitIsNotRead() throws {
    let rig = try PipelineRig.inMemory(screenshots: true)
    rig.pipeline.apply(on(rig) { $0.maxItemSizeMB = 1 })

    let path = rig.takeScreenshot(
      "Screenshot 1.png", bytes: Data(count: CaptureRules.bytesPerMB + 1))

    #expect(rig.shotFiles.sizeReads == [path])
    #expect(rig.shotFiles.contentReads.isEmpty)
    #expect(
      rig.lastEvent
        == .skippedByRules(
          .tooLarge(byteCount: CaptureRules.bytesPerMB + 1, limit: CaptureRules.bytesPerMB)))
  }

  @Test func aScreenshotAtTheSizeLimitIsStored() throws {
    let rig = try PipelineRig.inMemory(screenshots: true)
    rig.pipeline.apply(on(rig) { $0.maxItemSizeMB = 1 })

    rig.takeScreenshot("Screenshot 1.png", bytes: Data(count: CaptureRules.bytesPerMB))

    #expect(try storedScreenshots(rig).count == 1)
  }

  @Test func theScreenshotAppOnTheIgnoreListSkipsScreenshots() throws {
    let rig = try PipelineRig.inMemory(screenshots: true)
    rig.pipeline.apply(on(rig) { $0.ignoredApps = ["com.apple.Screenshot.Launcher"] })

    rig.takeScreenshot("Screenshot 1.png")

    #expect(rig.shotFiles.anyRead == false)
    #expect(rig.lastEvent == .skippedByRules(.ignoredApp("com.apple.screenshot.launcher")))
  }

  @Test func theImageTypeOnTheUsersSkipListSkipsScreenshots() throws {
    let rig = try PipelineRig.inMemory(screenshots: true)
    rig.pipeline.apply(on(rig) { $0.skippedTypes = ["public.png"] })

    rig.takeScreenshot("Screenshot 1.png")

    #expect(rig.shotFiles.anyRead == false)
    #expect(rig.lastEvent == .skippedByRules(.skippedType("public.png")))
  }

  // MARK: files that are not screenshots to keep

  /// A screen recording has the screen capture mark too, and can be
  /// gigabytes. It is never read.
  @Test(arguments: ["Screen Recording 1.mov", "notes.txt", "no extension"])
  func aFileThatIsNotAnImageIsNeverRead(_ name: String) throws {
    let rig = try PipelineRig.inMemory(screenshots: true)
    rig.pipeline.apply(on(rig))

    rig.takeScreenshot(name)

    #expect(rig.shotFiles.anyRead == false)
    #expect(try storedScreenshots(rig).isEmpty)
  }

  /// A read error (the user denied the Desktop prompt, the file is gone) is
  /// reported as a step only: the file name can hold what the screenshot
  /// shows (AGENTS.md rule 7).
  @Test func aFileThatCannotBeReadIsReportedAsAStepOnly() throws {
    let rig = try PipelineRig.inMemory(screenshots: true)
    rig.pipeline.apply(on(rig))
    let path = PipelineRig.desktop + "/Screenshot 1.png"
    rig.shotFolders.add(path, createdAt: PipelineRig.shotStart.addingTimeInterval(5))
    rig.shotFiles.set(path, nil)

    rig.shotEvents.changed(path)

    #expect(rig.lastEvent == .failed(.screenshotRead))
    #expect(try storedScreenshots(rig).isEmpty)
  }

  @Test func anEmptyFileIsReportedAndNotStored() throws {
    let rig = try PipelineRig.inMemory(screenshots: true)
    rig.pipeline.apply(on(rig))

    rig.takeScreenshot("Screenshot 1.png", bytes: Data())

    #expect(rig.lastEvent == .failed(.screenshotRead))
    #expect(try storedScreenshots(rig).isEmpty)
  }

  /// No screenshot parts given (the helper without a store, or a host
  /// build that leaves them out): the setting does nothing.
  @Test func withoutScreenshotPartsTheSettingDoesNothing() throws {
    let rig = try PipelineRig.inMemory(screenshots: false)

    rig.pipeline.apply(on(rig))
    rig.sweepTicker.fire()

    #expect(rig.shotEvents.watches.isEmpty)
    #expect(rig.sweepTicker.activeIntervals == [.seconds(3600)])
  }
}
