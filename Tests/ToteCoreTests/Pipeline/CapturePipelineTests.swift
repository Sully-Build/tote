import Foundation
import Testing

@testable import ToteCore

/// The join of capture (S3), rules (S4), detection (S5) and the store (S2),
/// and how host settings drive it.
@MainActor @Suite struct CapturePipelineTests {
  typealias P = ToteProtocol

  // MARK: waiting for the host

  /// A host may have saved `paused: true`. Until its settings arrive the
  /// helper does not know, so it reads nothing.
  @Test func nothingIsReadBeforeTheHostSendsSettings() throws {
    let rig = try PipelineRig.inMemory()
    rig.copyText("before settings")
    rig.poll()

    #expect(rig.pollTicker.activeIntervals.isEmpty)
    #expect(rig.pasteboard.contentCalls == 0)
    #expect(rig.events.isEmpty)
    #expect(rig.pipeline.isCapturing == false)
  }

  @Test func theFirstSettingsStartCaptureButACopyMadeBeforeThemIsNotStored() throws {
    let rig = try PipelineRig.inMemory()
    rig.copyText("before settings")

    rig.pipeline.apply(rig.settings())
    rig.poll()

    #expect(rig.pipeline.isCapturing)
    #expect(rig.pollTicker.activeIntervals == [.milliseconds(250)])
    #expect(try rig.storedTexts() == [])
    rig.copyText("after settings")
    rig.poll()
    #expect(try rig.storedTexts() == ["after settings"])
  }

  @Test func settingsSentAgainDoNotStartASecondTimer() throws {
    let rig = try PipelineRig.inMemory()
    rig.pipeline.apply(rig.settings())
    rig.pipeline.apply(rig.settings())

    #expect(rig.pollTicker.activeIntervals == [.milliseconds(250)])
    #expect(rig.sweepTicker.activeIntervals == [.seconds(3600)])
  }

  // MARK: what is stored

  @Test func aStoredClipHasItsTextKindTagsAndApp() throws {
    let rig = try PipelineRig.inMemory()
    rig.pipeline.apply(rig.settings())
    rig.copyText("https://example.com/a")
    rig.poll()

    let clip = try #require(try rig.store.recentClips(limit: 1).first)
    #expect(clip.text == "https://example.com/a")
    #expect(clip.kind == .link)
    #expect(clip.sourceApp == "com.apple.TextEdit")
    #expect(clip.sourceAppName == "TextEdit")
    #expect(try rig.store.tags(of: clip.id) == [.url])
    #expect(rig.lastEvent == .stored(clip.id, isNew: true))
  }

  @Test func everyItemAndTypeIsStoredInPasteboardOrder() throws {
    let rig = try PipelineRig.inMemory()
    rig.pipeline.apply(rig.settings())
    rig.pasteboard.copy([
      [(.fileURL, Data(utf8: "file:///a.txt")), (.plainText, Data(utf8: "a.txt"))],
      [(.fileURL, Data(utf8: "file:///b.txt"))],
    ])
    rig.poll()

    let clip = try #require(try rig.store.recentClips(limit: 1).first)
    #expect(clip.kind == .file)
    #expect(clip.text == "a.txt")
    let stored = try rig.store.representations(clipID: clip.id).map { ($0.item, $0.type) }
    #expect(stored.map(\.0) == [0, 0, 1])
    #expect(stored.map(\.1) == [.fileURL, .plainText, .fileURL])
  }

  @Test func theSameContentCopiedAgainIsOneClip() throws {
    let rig = try PipelineRig.inMemory()
    rig.pipeline.apply(rig.settings())
    rig.copyText("twice")
    rig.poll()
    rig.copyText("twice")
    rig.poll()

    #expect(try rig.store.clipCount() == 1)
    guard case .stored(_, let isNew) = rig.lastEvent else {
      Issue.record("second copy was not stored")
      return
    }
    #expect(isNew == false)
  }

  // MARK: settings applied live

  @Test func pauseSkipsWithoutReadingAndResumeCapturesAgain() throws {
    let rig = try PipelineRig.inMemory()
    rig.pipeline.apply(rig.settings { $0.paused = true })
    rig.copyText("while paused")
    rig.poll()

    #expect(rig.lastEvent == .skippedByCapture(.paused))
    #expect(rig.pasteboard.contentCalls == 0)

    rig.pipeline.apply(rig.settings { $0.paused = false })
    rig.poll()
    #expect(try rig.storedTexts() == [])
    rig.copyText("after resume")
    rig.poll()
    #expect(try rig.storedTexts() == ["after resume"])
  }

  /// Review round 1: a quick pause and resume, with no poll in between,
  /// must not store the copy made while paused, nor read it.
  @Test func resumeBeforeThePollDoesNotStoreTheCopyMadeWhilePaused() throws {
    let rig = try PipelineRig.inMemory()
    rig.pipeline.apply(rig.settings { $0.paused = true })
    rig.copyText("copied while paused")

    rig.pipeline.apply(rig.settings { $0.paused = false })
    rig.poll()

    #expect(try rig.storedTexts() == [])
    #expect(rig.pasteboard.contentCalls == 0)
    #expect(rig.lastEvent == .skippedByCapture(.paused))
    rig.copyText("after resume")
    rig.poll()
    #expect(try rig.storedTexts() == ["after resume"])
  }

  /// The user's skipped types and the built-in password-manager types are
  /// checked by the watcher before any content is read (S4 adapter).
  @Test(arguments: ["com.example.secret-type", "com.agilebits.onepassword"])
  func aSkippedTypeIsSkippedBeforeAnyContentIsRead(type: String) throws {
    let rig = try PipelineRig.inMemory()
    rig.pipeline.apply(rig.settings { $0.skippedTypes = ["com.example.secret-type"] })
    rig.copyText("secret", extra: [(PasteboardType(type), Data())])
    rig.poll()

    #expect(rig.lastEvent == .skippedByCapture(.skippedType(PasteboardType(type))))
    #expect(rig.pasteboard.dataReads.isEmpty)
    #expect(try rig.storedTexts() == [])
  }

  @Test func aSkippedTypeRemovedFromTheSettingsIsStoredAgain() throws {
    let rig = try PipelineRig.inMemory()
    rig.pipeline.apply(rig.settings { $0.skippedTypes = ["com.example.t"] })
    rig.pipeline.apply(rig.settings())
    rig.copyText("now kept", extra: [(PasteboardType("com.example.t"), Data())])
    rig.poll()

    #expect(try rig.storedTexts() == ["now kept"])
  }

  @Test func anIgnoredAppIsSkipped() throws {
    let rig = try PipelineRig.inMemory()
    rig.pipeline.apply(rig.settings { $0.ignoredApps = ["COM.apple.textedit "] })
    rig.copyText("from an ignored app")
    rig.poll()

    #expect(rig.lastEvent == .skippedByRules(.ignoredApp("com.apple.textedit")))
    #expect(try rig.storedTexts() == [])
  }

  @Test func aCopyOverTheSizeLimitIsSkippedAndOneAtTheLimitIsKept() throws {
    let rig = try PipelineRig.inMemory()
    rig.pipeline.apply(rig.settings { $0.maxItemSizeMB = 1 })
    rig.pasteboard.copy([(.png, Data(count: 1_000_001))])
    rig.poll()
    #expect(rig.lastEvent == .skippedByRules(.tooLarge(byteCount: 1_000_001, limit: 1_000_000)))

    rig.pasteboard.copy([(.png, Data(count: 1_000_000))])
    rig.poll()
    #expect(try rig.store.clipCount() == 1)
  }

  @Test func sensitiveTextIsSkipped() throws {
    let rig = try PipelineRig.inMemory()
    rig.pipeline.apply(rig.settings())
    rig.copyText("card 4111 1111 1111 1111 exp 12/30")
    rig.poll()

    #expect(rig.lastEvent == .skippedByRules(.sensitiveContent(.cardNumber)))
    #expect(try rig.storedTexts() == [])
  }

  /// A copy is judged by the rules in force when it was seen, even if the
  /// store work runs after the host changed them.
  @Test func storeWorkRunsOnTheWorkerWithTheRulesOfThatMoment() throws {
    let worker = HeldWorker()
    let rig = try PipelineRig.inMemory(worker: worker)
    rig.pipeline.apply(rig.settings())
    worker.runAll()
    rig.copyText("seen while running")
    rig.poll()
    #expect(try rig.storedTexts() == [])

    rig.pipeline.apply(rig.settings { $0.ignoredApps = ["com.apple.textedit"] })
    worker.runAll()

    #expect(try rig.storedTexts() == ["seen while running"])
  }

  @Test func aStoreFailureIsReportedAndCaptureGoesOn() throws {
    let clock = ManualClock()
    let store = try ClipStore.inMemory(blobs: FailingBlobStore(), now: { clock.now })
    let rig = PipelineRig(store: store, clock: clock)
    rig.pipeline.apply(rig.settings())
    rig.pasteboard.copy([(.png, Data(count: ClipStore.inlineLimit + 1))])
    rig.poll()

    #expect(rig.lastEvent == .failed(.store))
    rig.copyText("next one")
    rig.poll()
    #expect(try rig.storedTexts() == ["next one"])
  }

  // MARK: retention

  @Test(arguments: [
    (P.Retention.days7, Retention.days7), (.days15, .days15), (.days30, .days30),
    (.days90, .days90), (.forever, .forever),
  ])
  func theHostRetentionMapsToTheStoreRetention(wire: P.Retention, store: Retention) {
    #expect(Retention(wire) == store)
  }

  /// Retention is unknown until the host's settings arrive: sweeping with
  /// the 30-day default would delete clips a 90-day host keeps.
  @Test func noSweepBeforeTheHostSettings() throws {
    let rig = try PipelineRig.inMemory()
    _ = try rig.store.insert(StoreFixtures.text("40 days old"))
    rig.storeClock.advance(days: 40)
    rig.sweepTicker.fire()

    #expect(rig.sweepTicker.activeIntervals.isEmpty)
    #expect(try rig.store.clipCount() == 1)
  }

  @Test func theFirstSettingsSweepAtOnceAndThenEveryHour() throws {
    let rig = try PipelineRig.inMemory()
    _ = try rig.store.insert(StoreFixtures.text("40 days old"))
    rig.storeClock.advance(days: 40)

    rig.pipeline.apply(rig.settings { $0.retention = .days30 })

    #expect(rig.events == [.swept(deleted: 1)])
    #expect(rig.sweepTicker.activeIntervals == [.seconds(3600)])
    _ = try rig.store.insert(StoreFixtures.text("new"))
    rig.storeClock.advance(days: 31)
    rig.sweepTicker.fire()
    #expect(rig.lastEvent == .swept(deleted: 1))
    #expect(try rig.store.clipCount() == 0)
  }

  @Test func aShorterRetentionSweepsAtOnceAndTheSameSettingsDoNot() throws {
    let rig = try PipelineRig.inMemory()
    _ = try rig.store.insert(StoreFixtures.text("40 days old"))
    rig.storeClock.advance(days: 40)
    rig.pipeline.apply(rig.settings { $0.retention = .days90 })
    #expect(try rig.store.clipCount() == 1)

    rig.pipeline.apply(rig.settings { $0.retention = .days90 })
    #expect(rig.events == [.swept(deleted: 0)])

    rig.pipeline.apply(rig.settings { $0.retention = .days30 })
    #expect(rig.events == [.swept(deleted: 0), .swept(deleted: 1)])
    #expect(try rig.store.clipCount() == 0)
  }

  // MARK: status and access

  @Test func statusHasTheClipCountAndChangesAreReported() throws {
    let rig = try PipelineRig.inMemory()
    _ = try rig.store.insert(StoreFixtures.text("from an earlier run"))
    let fresh = PipelineRig(store: rig.store, clock: rig.storeClock)
    let permissions = P.Permissions(accessibility: .granted, screenRecording: .notGranted)
    #expect(fresh.pipeline.status(permissions: permissions).clipCount == 1)

    fresh.pipeline.apply(fresh.settings())
    let changesBefore = fresh.changes
    fresh.copyText("one more")
    fresh.poll()

    let status = fresh.pipeline.status(permissions: permissions)
    #expect(status.clipCount == 2)
    #expect(status.permissions == permissions)
    #expect(fresh.changes > changesBefore)
  }

  @Test func statusHasThePasteboardAccessAndItsCount() throws {
    let rig = try PipelineRig.inMemory()
    rig.pipeline.apply(rig.settings())
    rig.pasteboard.behavior = .alwaysDeny
    rig.copyText("not allowed")
    rig.poll()

    let status = rig.pipeline.status(
      permissions: P.Permissions(accessibility: .notGranted, screenRecording: .notGranted))
    #expect(status.pasteboardAccess == P.PasteboardAccess(state: .denied, copiesNotSaved: 1))
    #expect(rig.pasteboard.contentCalls == 0)
  }

  @Test func aRequestForAccessIsAnsweredByTheWatcher() throws {
    let rig = try PipelineRig.inMemory()
    rig.pasteboard.behavior = .default
    rig.copyText("on the pasteboard")

    let answer = rig.pipeline.answer(P.PasteboardRequestAccessMessage(id: "r1"))

    #expect(
      answer
        == .pasteboardAccess(
          P.PasteboardAccessMessage(
            replyTo: "r1", result: .asked,
            pasteboardAccess: P.PasteboardAccess(state: .needsAccess, copiesNotSaved: 0))))
    #expect(try rig.storedTexts() == [])
  }
}

/// A blob store whose writes fail, to prove a store error does not stop
/// capture.
final class FailingBlobStore: BlobStore {
  struct WriteFailed: Error {}
  func write(_ data: Data, hash: String) throws { throw WriteFailed() }
  func read(hash: String) throws -> Data { throw WriteFailed() }
  func remove(hash: String) throws {}
  func allHashes() throws -> Set<String> { [] }
  func url(for hash: String) -> URL {
    URL(fileURLWithPath: "/failing").appendingPathComponent(hash)
  }
}
