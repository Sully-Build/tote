import Foundation
import Testing
import os

@testable import ToteCore

/// The shelf's colour picker and text capture tools (BUILD_PLAN S15;
/// DESIGN.md decisions 13 and 15, section 6). Every system part is a fake:
/// no test opens NSColorSampler, selects or captures the real screen, or
/// reads or asks for Screen Recording.
///
/// Time limit: a bug in the busy or cancel paths can leave a test waiting
/// on a held fake; the limit turns that into a failure.
@MainActor @Suite(.timeLimit(.minutes(1))) struct ShelfToolsTests {
  static let picked = ToolRig.picked

  // MARK: colour picker

  @Test func aPickedColourBecomesAColourClipFromTheAppInFront() async throws {
    let rig = try ToolRig()
    rig.applySettings()

    let outcome = await rig.tools.use(.colorPicker)

    let clip = try #require(try rig.clips().first)
    #expect(outcome == .stored(clip.id))
    #expect(try rig.clips().count == 1)
    #expect(clip.kind == .color)
    #expect(clip.text == "#E07A5F")
    #expect(clip.sourceApp == "com.apple.TextEdit")
    #expect(clip.sourceAppName == "TextEdit")
    #expect(try rig.store.tags(of: clip.id) == [.color])
    #expect(rig.pipelineRig.lastEvent == .stored(clip.id, isNew: true))
    #expect(rig.pipelineRig.changes > 0)
  }

  /// The loupe needs the whole screen, and the open shelf covers its top.
  /// The shelf opens again to show the new clip (newest, selected).
  @Test func theShelfClosesBeforeTheLoupeAndOpensAgainOnTheNewClip() async throws {
    let rig = try ToolRig()
    rig.applySettings()

    _ = await rig.tools.use(.colorPicker)

    #expect(rig.log.entries == ["close", "sampler", "copy", "show"])
  }

  @Test func aCancelledPickStoresNothingAndLeavesTheShelfClosed() async throws {
    let rig = try ToolRig()
    rig.applySettings()
    rig.sampler.color = nil

    let outcome = await rig.tools.use(.colorPicker)

    #expect(outcome == .cancelled)
    #expect(try rig.clips().isEmpty)
    #expect(rig.log.entries == ["close", "sampler"])
  }

  @Test func theSameColourPickedTwiceIsOneClip() async throws {
    let rig = try ToolRig()
    rig.applySettings()

    let first = await rig.tools.use(.colorPicker)
    let second = await rig.tools.use(.colorPicker)

    let clip = try #require(try rig.clips().first)
    #expect(try rig.clips().count == 1)
    #expect(first == .stored(clip.id))
    #expect(second == .stored(clip.id))
  }

  /// Nothing is captured before the host's settings (W1), so a tool does
  /// not open either: the rules are not known yet.
  @Test func beforeTheHostSettingsNoToolOpens() async throws {
    let rig = try ToolRig()

    #expect(await rig.tools.use(.colorPicker) == .notReady)
    #expect(await rig.tools.use(.textCapture) == .notReady)
    #expect(rig.log.entries.isEmpty)
    #expect(rig.screen.requests == 0)
  }

  enum Refusal: CaseIterable, Sendable {
    case paused, appInFrontIgnored, plainTextSkipped

    func apply(_ settings: inout ToteProtocol.Settings) {
      switch self {
      case .paused: settings.paused = true
      case .appInFrontIgnored: settings.ignoredApps = ["com.apple.textedit"]
      case .plainTextSkipped: settings.skippedTypes = ["public.utf8-plain-text"]
      }
    }

    var reason: CopySkipReason {
      switch self {
      case .paused: .paused
      case .appInFrontIgnored: .ignoredApp("com.apple.textedit")
      case .plainTextSkipped: .skippedType("public.utf8-plain-text")
      }
    }
  }

  /// The rules a copy meets (S4) hold for a tool clip too. The ones known
  /// before any content are checked before the loupe or the selection
  /// opens, so the user does not pick something that cannot be kept.
  @Test(arguments: Refusal.allCases)
  func aRuleThatRefusesEveryToolClipStopsTheToolBeforeItOpens(_ refusal: Refusal) async throws {
    let rig = try ToolRig(granted: false)
    rig.applySettings(refusal.apply)
    let reason = refusal.reason

    #expect(await rig.tools.use(.colorPicker) == .skipped(reason))
    #expect(await rig.tools.use(.textCapture) == .skipped(reason))
    #expect(rig.log.entries.isEmpty)
    #expect(rig.ledger.hasAsked == false)
    #expect(try rig.clips().isEmpty)
    #expect(rig.pasteboard.writes.isEmpty)
  }

  @Test func aSecondToolWhileTheLoupeIsUpIsRefused() async throws {
    let rig = try ToolRig()
    rig.applySettings()
    rig.sampler.holds = true

    let first = Task { await rig.tools.use(.colorPicker) }
    while !rig.sampler.isShowing { await Task.yield() }

    #expect(rig.tools.isUsingScreen)
    #expect(await rig.tools.use(.colorPicker) == .busy)
    #expect(await rig.tools.use(.textCapture) == .busy)
    #expect(rig.sampler.shows == 1)
    #expect(rig.area.captures == 0)
    rig.sampler.finish(Self.picked)
    #expect(await first.value != .busy)
    #expect(rig.tools.isUsingScreen == false)
  }

  @Test func quickNoteAndExpandAreNotThisSlicesTools() async throws {
    let rig = try ToolRig()
    rig.applySettings()

    #expect(await rig.tools.use(.quickNote) == nil)
    #expect(await rig.tools.use(.expand) == nil)
    #expect(rig.log.entries.isEmpty)
  }

  // MARK: text capture

  @Test func capturedTextBecomesATextClipFromTheAppInFront() async throws {
    let rig = try ToolRig()
    rig.applySettings()

    let outcome = await rig.tools.use(.textCapture)

    let clip = try #require(try rig.clips().first)
    #expect(outcome == .stored(clip.id))
    #expect(clip.kind == .text)
    #expect(clip.text == "Tote release plan")
    #expect(clip.sourceApp == "com.apple.TextEdit")
    #expect(try rig.store.representations(clipID: clip.id).map(\.type) == [ToolClip.textType])
    #expect(rig.recognizer.images == [.data(ToolRig.png)])
    #expect(rig.log.entries == ["close", "capture", "copy", "show"])
    #expect(rig.screen.requests == 0)
    #expect(rig.screen.settingsOpened == 0)
  }

  @Test func capturedTextGetsTypeDetectionAndTags() async throws {
    let rig = try ToolRig(recognizer: FakeRecognizer(text: "https://example.com/tote"))
    rig.applySettings()

    _ = await rig.tools.use(.textCapture)

    let clip = try #require(try rig.clips().first)
    #expect(clip.kind == .link)
    #expect(try rig.store.tags(of: clip.id) == [.url])
  }

  /// DESIGN.md decision 15: without Screen Recording, text capture asks
  /// first. The macOS prompt shows only once per app, so the first time
  /// Tote asks, and later it opens the Screen Recording settings instead
  /// of a click that does nothing.
  @Test func withoutScreenRecordingTheFirstUseAsks() async throws {
    let rig = try ToolRig(granted: false)
    rig.applySettings()

    let outcome = await rig.tools.use(.textCapture)

    #expect(outcome == .askedForScreenRecording)
    #expect(rig.screen.requests == 1)
    #expect(rig.screen.settingsOpened == 0)
    #expect(rig.ledger.hasAsked)
    #expect(rig.area.captures == 0)
    #expect(rig.recognizer.images.isEmpty)
    #expect(rig.log.entries == ["close", "request"])
    #expect(try rig.clips().isEmpty)
  }

  @Test func withoutScreenRecordingAfterAskingOnceItOpensTheSettings() async throws {
    let rig = try ToolRig(granted: false, asked: true)
    rig.applySettings()

    let outcome = await rig.tools.use(.textCapture)

    #expect(outcome == .openedScreenRecordingSettings)
    #expect(rig.screen.requests == 0)
    #expect(rig.screen.settingsOpened == 1)
    #expect(rig.area.captures == 0)
    #expect(rig.log.entries == ["close", "settings"])
  }

  @Test func onceGrantedTextCaptureRunsWithoutAskingAgain() async throws {
    let rig = try ToolRig(granted: false)
    rig.applySettings()
    _ = await rig.tools.use(.textCapture)
    rig.screen.granted = true

    let outcome = await rig.tools.use(.textCapture)

    #expect(outcome == .stored(try #require(try rig.clips().first).id))
    #expect(rig.screen.requests == 1)
    #expect(rig.area.captures == 1)
  }

  /// The colour picker uses NSColorSampler, which needs no permission.
  @Test func theColourPickerNeverAsksForScreenRecording() async throws {
    let rig = try ToolRig(granted: false)
    rig.applySettings()

    #expect(await rig.tools.use(.colorPicker) != .askedForScreenRecording)
    #expect(rig.screen.requests == 0)
    #expect(rig.screen.settingsOpened == 0)
    #expect(try rig.clips().count == 1)
  }

  @Test func aCancelledSelectionReadsNothing() async throws {
    let rig = try ToolRig()
    rig.applySettings()
    rig.area.result = .success(nil)

    #expect(await rig.tools.use(.textCapture) == .cancelled)
    #expect(rig.recognizer.images.isEmpty)
    #expect(try rig.clips().isEmpty)
    #expect(rig.log.entries == ["close", "capture"])
  }

  @Test func aFailedCaptureIsReported() async throws {
    let rig = try ToolRig()
    rig.applySettings()
    rig.area.result = .failure(FakeCaptureError())

    #expect(await rig.tools.use(.textCapture) == .failed(.capture))
    #expect(rig.recognizer.images.isEmpty)
    #expect(rig.tools.isUsingScreen == false)
  }

  /// R10: the shelf opens again, to say that no text was found.
  @Test func anAreaWithNoTextStoresNothing() async throws {
    let rig = try ToolRig(recognizer: FakeRecognizer(text: " \n "))
    rig.applySettings()

    #expect(await rig.tools.use(.textCapture) == .noText)
    #expect(try rig.clips().isEmpty)
    #expect(rig.log.entries == ["close", "capture", "show"])
  }

  /// The pattern checks (S4) run on the recognised text, as on a copy.
  @Test func sensitiveRecognisedTextIsNotStored() async throws {
    let rig = try ToolRig(recognizer: FakeRecognizer(text: "card 4111 1111 1111 1111 exp 12/30"))
    rig.applySettings()

    #expect(await rig.tools.use(.textCapture) == .skipped(.sensitiveContent(.cardNumber)))
    #expect(try rig.clips().isEmpty)
    #expect(rig.pipelineRig.lastEvent == .skippedByRules(.sensitiveContent(.cardNumber)))
  }

  @Test func theSizeLimitHoldsForRecognisedText() async throws {
    let rig = try ToolRig(
      recognizer: FakeRecognizer(text: String(repeating: "a", count: 1_100_000)))
    rig.applySettings { $0.maxItemSizeMB = 1 }

    #expect(
      await rig.tools.use(.textCapture)
        == .skipped(.tooLarge(byteCount: 1_100_000, limit: CaptureRules.bytesPerMB)))
    #expect(try rig.clips().isEmpty)
  }

  /// The first Vision read after a launch can fail while the model loads
  /// (W2); one more read, as the OCR worker does.
  @Test func aReadThatFailsOnceIsTriedOnceMore() async throws {
    let tries = OSAllocatedUnfairLock(initialState: 0)
    let rig = try ToolRig(
      recognizer: FakeRecognizer { _ in
        let attempt = tries.withLock { count in
          count += 1
          return count
        }
        if attempt == 1 { throw FakeCaptureError() }
        return "second try"
      })
    rig.applySettings()

    #expect(await rig.tools.use(.textCapture) == .stored(try #require(try rig.clips().first).id))
    #expect(rig.recognizer.images.count == 2)
    #expect(try rig.clips().first?.text == "second try")
  }

  @Test func aReadThatFailsTwiceIsReported() async throws {
    let rig = try ToolRig(recognizer: FakeRecognizer { _ in throw FakeCaptureError() })
    rig.applySettings()

    #expect(await rig.tools.use(.textCapture) == .failed(.textRecognition))
    #expect(rig.recognizer.images.count == 2)
    #expect(try rig.clips().isEmpty)
  }

  @Test func anUnreadableImageIsNotTriedAgain() async throws {
    let rig = try ToolRig(
      recognizer: FakeRecognizer { _ in throw TextRecognitionError.unreadableImage })
    rig.applySettings()

    #expect(await rig.tools.use(.textCapture) == .failed(.textRecognition))
    #expect(rig.recognizer.images.count == 1)
  }

  @Test func aCancelledToolTaskStoresNothing() async throws {
    let rig = try ToolRig(recognizer: FakeRecognizer(FakeRecognizer.hangs))
    rig.applySettings()

    let run = Task { await rig.tools.use(.textCapture) }
    while rig.recognizer.images.isEmpty { await Task.yield() }
    run.cancel()

    #expect(await run.value == .cancelled)
    #expect(rig.recognizer.images.count == 1)
    #expect(try rig.clips().isEmpty)
  }

  /// A run cancelled while the selection is up reads nothing, even when
  /// the selection then ends with a picture.
  @Test func aRunCancelledDuringTheSelectionReadsNothing() async throws {
    let rig = try ToolRig()
    rig.applySettings()
    rig.area.holds = true

    let run = Task { await rig.tools.use(.textCapture) }
    while !rig.area.isSelecting { await Task.yield() }
    run.cancel()
    rig.area.finish(ToolRig.png)

    #expect(await run.value == .cancelled)
    #expect(rig.recognizer.images.isEmpty)
    #expect(try rig.clips().isEmpty)
    #expect(rig.log.entries == ["close", "capture"])
  }

  /// Same for the loupe: a colour that arrives after the cancel is dropped.
  @Test func aRunCancelledWhileTheLoupeIsUpStoresNothing() async throws {
    let rig = try ToolRig()
    rig.applySettings()
    rig.sampler.holds = true

    let run = Task { await rig.tools.use(.colorPicker) }
    while !rig.sampler.isShowing { await Task.yield() }
    run.cancel()
    rig.sampler.finish(Self.picked)

    #expect(await run.value == .cancelled)
    #expect(try rig.clips().isEmpty)
    #expect(rig.log.entries == ["close", "sampler"])
  }

  // MARK: selection time limit (review round 1)

  /// A selection left open (the user walked away, a stuck crosshair) must
  /// not keep both tools `.busy` until the helper restarts. At the limit
  /// the selection is cancelled, which ends `screencapture`.
  @Test func aSelectionLeftOpenPastTheTimeLimitIsCancelledAndFreesTheScreen() async throws {
    let timer = FakeSelectionTimer()
    let rig = try ToolRig(sleep: timer.sleep)
    rig.applySettings()
    rig.area.holds = true

    let run = Task { await rig.tools.use(.textCapture) }
    while !rig.area.isSelecting { await Task.yield() }
    // A count wait, no yield count (ENV-8 review 1). Without a time limit
    // no timer ever starts: the suite's hang limit cancels this wait and
    // the test fails, not waits forever.
    await timer.started.wait(until: 1)
    guard !timer.waits.isEmpty else {
      rig.area.finish(nil)
      _ = await run.value
      Issue.record("the selection has no time limit")
      return
    }
    timer.expire()

    #expect(await run.value == .cancelled)
    #expect(timer.waits == [ShelfTools.selectionTimeLimit])
    #expect(rig.area.cancels == 1)
    #expect(rig.area.isSelecting == false)
    #expect(rig.tools.isUsingScreen == false)
    #expect(rig.recognizer.images.isEmpty)
    #expect(try rig.clips().isEmpty)
    // The screen is free: the next tool runs.
    #expect(await rig.tools.use(.colorPicker) == .stored(try #require(try rig.clips().first).id))
  }

  @Test func theSelectionTimeLimitIsTwoMinutes() {
    #expect(ShelfTools.selectionTimeLimit == .seconds(120))
  }

  /// A selection that ends in time stops the timer; the text is read.
  @Test func aSelectionThatEndsInTimeStopsTheTimer() async throws {
    let timer = FakeSelectionTimer()
    let rig = try ToolRig(sleep: timer.sleep)
    rig.applySettings()

    let outcome = await rig.tools.use(.textCapture)

    #expect(outcome == .stored(try #require(try rig.clips().first).id))
    #expect(timer.waits == [ShelfTools.selectionTimeLimit])
    #expect(timer.cancelled == 1)
    #expect(rig.area.cancels == 0)
  }

  /// A cancelled run ends the selection on screen, not only the wait.
  @Test func aCancelledRunEndsTheSelection() async throws {
    let rig = try ToolRig()
    rig.applySettings()
    rig.area.holds = true

    let run = Task { await rig.tools.use(.textCapture) }
    while !rig.area.isSelecting { await Task.yield() }
    run.cancel()

    #expect(await run.value == .cancelled)
    #expect(rig.area.cancels == 1)
    #expect(rig.tools.isUsingScreen == false)
    #expect(rig.recognizer.images.isEmpty)
  }

  /// A capture that reports the cancel by throwing is a cancel, not a
  /// failure (no `event.error` for the host).
  @Test func aCaptureThatThrowsCancellationIsACancel() async throws {
    let rig = try ToolRig()
    rig.applySettings()
    rig.area.cancellationOnCapture = true

    #expect(await rig.tools.use(.textCapture) == .cancelled)
    #expect(rig.tools.isUsingScreen == false)
  }

  /// The screen is free again once the selection ends, so the colour
  /// picker can open while the text is still being read.
  @Test func theScreenIsFreeWhileTheTextIsRead() async throws {
    let reading = Signal()
    let release = Signal()
    let rig = try ToolRig(
      recognizer: FakeRecognizer { _ in
        reading.fire()
        await release.wait()
        return "slow text"
      })
    rig.applySettings()

    let capture = Task { await rig.tools.use(.textCapture) }
    await reading.wait()

    #expect(rig.tools.isUsingScreen == false)
    #expect(await rig.tools.use(.colorPicker) == .stored(try #require(try rig.clips().first).id))
    release.fire()
    #expect(await capture.value != .busy)
    #expect(try rig.clips().map(\.text).contains("slow text"))
  }

  @Test func aSecondTextCaptureWhileSelectingIsRefused() async throws {
    let rig = try ToolRig()
    rig.applySettings()
    rig.area.holds = true

    let first = Task { await rig.tools.use(.textCapture) }
    while !rig.area.isSelecting { await Task.yield() }

    #expect(await rig.tools.use(.textCapture) == .busy)
    #expect(rig.area.captures == 1)
    rig.area.finish(ToolRig.png)
    #expect(await first.value == .stored(try #require(try rig.clips().first).id))
  }

  @Test func aStoreFailureIsReported() async throws {
    let sink = FailingToolSink()
    let rig = try ToolRig(sink: sink)

    #expect(await rig.tools.use(.colorPicker) == .failed(.store))
    #expect(await rig.tools.use(.textCapture) == .failed(.store))
    #expect(sink.stores == 2)
    #expect(rig.log.entries == ["close", "sampler", "show", "close", "capture", "show"])
  }

  // MARK: the copy (R10, user decision Q14)

  /// Both tools put their result on the clipboard too, so ⌘V pastes it at
  /// once. The copy is the clip's own text, one plain-text item.
  @Test func bothToolsCopyTheirResult() async throws {
    let rig = try ToolRig()
    rig.applySettings()

    _ = await rig.tools.use(.colorPicker)
    _ = await rig.tools.use(.textCapture)

    #expect(rig.pasteboard.texts == ["#E07A5F", "Tote release plan"])
    #expect(rig.pasteboard.writes.allSatisfy { $0.count == 1 })
    #expect(
      rig.pasteboard.writes.allSatisfy {
        $0.first?.representations.map(\.type) == [ToolClip.textType]
      })
  }

  /// Tote's own write is marked, so the watcher skips it: one tool use is
  /// one clip, and the clip is not stored again from the clipboard.
  @Test(arguments: [ShelfTool.colorPicker, .textCapture])
  func theCopyIsNotCapturedAgain(_ tool: ShelfTool) async throws {
    let rig = try ToolRig()
    rig.applySettings()
    let outcome = await rig.tools.use(tool)
    let stored = try #require(try rig.clips().first)
    rig.pipelineRig.storeClock.advance(seconds: 5)

    rig.pipelineRig.poll()

    #expect(outcome == .stored(stored.id))
    #expect(rig.pasteboard.writes.count == 1)
    #expect(rig.pipelineRig.lastEvent == .skippedByCapture(.ownWrite))
    #expect(try rig.clips() == [stored])
  }

  /// Nothing kept, nothing copied: a rule that refuses the result once it
  /// exists (a pattern check, the size limit, a pause turned on while the
  /// loupe was up), no text, a cancel or a failure leave the clipboard as
  /// it was.
  @Test func aResultThatIsNotKeptIsNotCopied() async throws {
    let card = try ToolRig(recognizer: FakeRecognizer(text: "4111 1111 1111 1111"))
    card.applySettings()
    #expect(await card.tools.use(.textCapture) == .skipped(.sensitiveContent(.cardNumber)))

    let blank = try ToolRig(recognizer: FakeRecognizer(text: " "))
    blank.applySettings()
    #expect(await blank.tools.use(.textCapture) == .noText)

    let cancelled = try ToolRig()
    cancelled.applySettings()
    cancelled.sampler.color = nil
    #expect(await cancelled.tools.use(.colorPicker) == .cancelled)

    let failing = try ToolRig(sink: FailingToolSink())
    #expect(await failing.tools.use(.colorPicker) == .failed(.store))

    for rig in [card, blank, cancelled, failing] {
      #expect(rig.pasteboard.writes.isEmpty)
      #expect(rig.pipelineRig.pasteboard.changeCount == 0)
    }
  }

  /// R12's `skipSecrets` holds for text capture as for a copy. Off: the
  /// secret is kept and copied, no message. On (the default): refused, not
  /// copied, and the shelf says "It looks like a secret".
  @Test(arguments: [false, true])
  func textCaptureFollowsTheSecretChecksSetting(_ skipSecrets: Bool) async throws {
    let rig = try ToolRig(recognizer: FakeRecognizer(text: "4111 1111 1111 1111"))
    rig.applySettings { $0.skipSecrets = skipSecrets }

    let outcome = try #require(await rig.tools.use(.textCapture))

    if skipSecrets {
      #expect(outcome == .skipped(.sensitiveContent(.cardNumber)))
      #expect(try rig.clips().isEmpty)
      #expect(rig.pasteboard.writes.isEmpty)
      #expect(ShelfToolMessage(outcome)?.detail == "It looks like a secret")
    } else {
      let clip = try #require(try rig.clips().first)
      #expect(outcome == .stored(clip.id))
      #expect(rig.pasteboard.texts == ["4111 1111 1111 1111"])
      #expect(ShelfToolMessage(outcome) == nil)
    }
    #expect(rig.log.entries.last == "show")
  }

  /// Pause turned on while the loupe is up: the clip meets the rules of the
  /// moment it is stored, so it is refused and not copied. The shelf opens
  /// again to say so.
  @Test func pauseWhileTheLoupeIsUpStopsTheClipAndTheCopy() async throws {
    let rig = try ToolRig()
    rig.applySettings()
    rig.sampler.holds = true
    let run = Task { await rig.tools.use(.colorPicker) }
    while !rig.sampler.isShowing { await Task.yield() }

    rig.applySettings { $0.paused = true }
    rig.sampler.finish(Self.picked)

    #expect(await run.value == .skipped(.paused))
    #expect(try rig.clips().isEmpty)
    #expect(rig.pasteboard.writes.isEmpty)
    #expect(rig.log.entries == ["close", "sampler", "show"])
  }

  /// The clip is kept even when the clipboard write fails; the outcome
  /// says so, and the shelf opens on the clip.
  @Test func aFailedCopyKeepsTheClip() async throws {
    let rig = try ToolRig()
    rig.applySettings()
    rig.pasteboard.succeeds = false

    let outcome = await rig.tools.use(.colorPicker)

    let clip = try #require(try rig.clips().first)
    #expect(outcome == .storedNotCopied(clip.id))
    #expect(rig.log.entries == ["close", "sampler", "copy", "show"])
  }

  // MARK: the shelf after a tool (R10, user decision Q15)

  /// A failure after the shelf closed opens it again, to show the message.
  @Test func aFailureOpensTheShelfAgain() async throws {
    let rig = try ToolRig()
    rig.applySettings()
    rig.area.result = .failure(FakeCaptureError())

    #expect(await rig.tools.use(.textCapture) == .failed(.capture))
    #expect(rig.log.entries == ["close", "capture", "show"])
  }

  /// A rule that refuses before anything opens leaves the shelf open as it
  /// was: no close, so no second open either.
  @Test func anEarlyRefusalNeitherClosesNorOpensTheShelf() async throws {
    let rig = try ToolRig()
    rig.applySettings { $0.paused = true }

    #expect(await rig.tools.use(.textCapture) == .skipped(.paused))
    #expect(rig.log.entries.isEmpty)
  }

  // MARK: Vision gate (decisions.md: one Vision read at a time)

  /// Production text capture reads through `VisionGate.shared`, the gate
  /// the background OCR worker uses.
  @Test func theDefaultRecognizerUsesTheSharedVisionGate() throws {
    let rig = try ToolRig()
    let tools = ShelfTools(
      sink: rig.pipelineRig.pipeline, frontmost: rig.pipelineRig.frontmost,
      clock: rig.pipelineRig.captureClock, colorSampler: rig.sampler, screenRecording: rig.screen,
      askLedger: rig.ledger, areaCapture: rig.area, pasteboard: rig.pasteboard, closeShelf: {},
      showShelf: {})

    let recognizer = try #require(tools.recognizer as? VisionTextRecognizer)
    #expect(recognizer.gate === VisionGate.shared)
  }

  /// A text capture waits behind a Vision read already running, and never
  /// starts Vision while the gate is held.
  @Test func textCaptureWaitsAtTheVisionGate() async throws {
    let queued = Signal()
    let gate = VisionGate(didQueue: { queued.fire() })
    let holding = Signal()
    let releaseGate = Signal()
    let holder = Task.detached {
      try await gate.run {
        holding.fire()
        await releaseGate.wait()
      }
    }
    await holding.wait()
    let started = OSAllocatedUnfairLock(initialState: false)
    let rig = try ToolRig()
    rig.applySettings()
    let tools = ShelfTools(
      sink: rig.pipelineRig.pipeline, frontmost: rig.pipelineRig.frontmost,
      clock: rig.pipelineRig.captureClock, colorSampler: rig.sampler, screenRecording: rig.screen,
      askLedger: rig.ledger, areaCapture: rig.area, pasteboard: rig.pasteboard,
      recognizer: VisionTextRecognizer(
        gate: gate, beforePerform: { started.withLock { $0 = true } }),
      closeShelf: {}, showShelf: {})

    let run = Task { await tools.use(.textCapture) }
    await queued.wait()
    run.cancel()

    #expect(await run.value == .cancelled)
    #expect(started.withLock { $0 } == false)
    #expect(try rig.clips().isEmpty)
    releaseGate.fire()
    try await holder.value
  }

  // MARK: what the helper does with an outcome

  nonisolated static let outcomes: [(ToolOutcome, String?)] = [
    (.stored(1), nil), (.cancelled, nil), (.busy, nil), (.notReady, nil),
    (.skipped(.paused), nil), (.noText, nil), (.askedForScreenRecording, nil),
    (.openedScreenRecordingSettings, nil),
    (.failed(.capture), "tool: could not capture the screen area"),
    (.failed(.textRecognition), "tool: could not read text in the screen area"),
    (.failed(.store), "tool: could not store the clip"),
    (.storedNotCopied(1), "tool: could not write the clipboard"),
  ]

  /// Failures reach the host as `event.error` with a fixed text: never the
  /// colour or the text (AGENTS.md rule 7).
  @Test(arguments: outcomes)
  func onlyFailuresAreSentToTheHost(_ outcome: ToolOutcome, _ message: String?) {
    #expect(outcome.errorEvent?.message == message)
    #expect(outcome.errorEvent.map(\.code) == (message == nil ? nil : .internal))
    #expect(outcome.errorEvent?.replyTo == nil)
  }
}

/// "Asked once" survives a restart: it lives in the store's settings table.
@Suite struct StoreScreenRecordingAskLedgerTests {
  @MainActor @Test func notAskedUntilMarkedThenAskedForGood() throws {
    let folder = try StoreFixtures.temporaryFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let ledger = StoreScreenRecordingAskLedger(store: try ClipStore(dataDir: folder))
    #expect(ledger.hasAsked == false)

    ledger.markAsked()

    #expect(ledger.hasAsked)
    #expect(StoreScreenRecordingAskLedger(store: try ClipStore(dataDir: folder)).hasAsked)
  }

  /// The helper is exiting: a selection still on screen ends with it.
  @Test @MainActor func stopEndsTheAreaCapture() throws {
    let rig = try ToolRig()
    rig.tools.stop()
    #expect(rig.area.stops == 1)
  }
}
