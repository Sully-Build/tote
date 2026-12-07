import Foundation
import Testing

@testable import ToteCore

/// The live helper's connections (audit finding 5): settings to capture,
/// capture to status and shelf, shelf to paste and the host, sweeps to
/// exports, hotkeys and tools. Every system part is a fake: the
/// pasteboard, keys, Accessibility, the export folder, the notch and the
/// host's pipe. `main.swift` only builds the real ones.
@MainActor @Suite(.timeLimit(.minutes(1))) struct HelperAssemblyTests {
  typealias P = ToteProtocol

  final class FakeNotch: HelperNotch {
    var closes = 0
    var opens = 0
    var screens: [[P.ScreenSetting]] = []
    /// The open shelf's panel is key, as after a click or Enter in it.
    var holdsKeyFocus = false
    let waiters = KeyFocusWaiters()
    func whenKeyFocusReleased(_ released: @escaping @MainActor () -> Void)
      -> any NotchCancellable
    {
      waiters.add(released)
    }
    /// The closed panel orders out and gives key focus back.
    func releaseKeyFocus() {
      holdsKeyFocus = false
      waiters.check(holdsKeyFocus: false)
    }
    func closeAfterPaste() { closes += 1 }
    func openFromShortcut() { opens += 1 }
    func update(screens: [P.ScreenSetting]) { self.screens.append(screens) }
  }

  final class FakeSink: HelperMessageSink {
    var sent: [P.HelperMessage] = []
    /// Counts sends, so a test waits for one with no clock (ENV-8).
    let sends = CountSignal()
    func send(_ messages: [P.HelperMessage]) {
      sent += messages
      sends.add()
    }

    /// Waits until `condition` holds, woken by each send. No clock and no
    /// yield count: the suite's time limit is the hang limit.
    @MainActor func untilSent(_ condition: () -> Bool) async {
      while !Task.isCancelled {
        let seen = sends.count
        if condition() { return }
        await sends.wait(until: seen + 1)
      }
    }

    var statuses: [P.Status] {
      sent.compactMap { if case .status(let message) = $0 { message.status } else { nil } }
    }
    var errors: [P.ErrorEventMessage] {
      sent.compactMap { if case .eventError(let error) = $0 { error } else { nil } }
    }
  }

  final class FakeToolRunner: ShelfToolRunner {
    var used: [ShelfTool] = []
    var stops = 0
    func stop() { stops += 1 }
    var outcome: ToolOutcome? = .stored(1)
    let close: @MainActor () -> Void
    let show: @MainActor () -> Void
    init(close: @escaping @MainActor () -> Void, show: @escaping @MainActor () -> Void) {
      self.close = close
      self.show = show
    }
    func use(_ tool: ShelfTool) async -> ToolOutcome? {
      used.append(tool)
      return outcome
    }
  }

  let rig: PipelineRig
  let paste = PasteRig(trusted: true)
  let folder = HostClipExporterTests.FakeExportFolder()
  let registrar = FakeHotkeyRegistrar()
  let notch = FakeNotch()
  let sink = FakeSink()
  let assembly: HelperAssembly
  let logs = Logs()
  let later = Later()
  let toolBox = ToolBox()
  /// The shelf's clock (ENV-8): the undo window and the tool message move
  /// only when a test advances it.
  let shelfClock = FakeScheduler()

  final class Logs { var lines: [String] = [] }
  final class ToolBox { var runner: FakeToolRunner? }
  /// Work the assembly put off until after the answer; the test runs it.
  @MainActor final class Later {
    var work: [@MainActor () -> Void] = []
    func runAll() {
      let pending = work
      work = []
      for job in pending { job() }
    }
  }

  init() throws {
    rig = try PipelineRig.inMemory()
    assembly = Self.assemble(
      store: rig.store, pipeline: rig.pipeline, paste: paste, folder: folder,
      registrar: registrar, logs: logs, later: later, toolBox: toolBox, shelfClock: shelfClock)
    assembly.notch = notch
    assembly.output = sink
  }

  static func assemble(
    store: ClipStore?, pipeline: CapturePipeline?, paste: PasteRig,
    folder: (any ExportFolder)?, registrar: FakeHotkeyRegistrar, logs: Logs, later: Later,
    toolBox: ToolBox, storeError: P.ErrorEventMessage? = nil, dataDir: URL? = nil,
    shelfClock: FakeScheduler = FakeScheduler(), ocrHold: OCRHold? = nil
  ) -> HelperAssembly {
    HelperAssembly(
      HelperAssembly.Parts(
        store: store, storeError: storeError, pipeline: pipeline, dataDir: dataDir,
        paster: paste.paster,
        exportFolder: folder, hotkeys: registrar,
        permissions: { P.Permissions(accessibility: .granted, screenRecording: .notGranted) },
        hostName: "Sully",
        symbols: CardButtonTests.FakeSymbols(),
        makeTools: { _, _, close, show in
          let runner = FakeToolRunner(close: close, show: show)
          toolBox.runner = runner
          return runner
        },
        log: { logs.lines.append($0) },
        afterReply: { later.work.append($0) }, shelfScheduler: shelfClock, ocrHold: ocrHold))
  }

  /// R14c rule A: the shelf the assembly makes opens and closes the hold
  /// the OCR worker waits on.
  @Test func theShelfHoldsOCRWhileTheNotchIsOpen() throws {
    let hold = OCRHold()
    let assembly = Self.assemble(
      store: rig.store, pipeline: rig.pipeline, paste: paste, folder: folder,
      registrar: registrar, logs: logs, later: later, toolBox: toolBox,
      shelfClock: shelfClock, ocrHold: hold)
    let shelf = try #require(assembly.shelf)

    shelf.opened()
    #expect(hold.isOpen)
    shelf.closed()
    #expect(!hold.isOpen)
  }

  // MARK: helpers

  func line(_ message: P.HostMessage) throws -> LineBuffer.Item {
    .line(try JSONEncoder().encode(message))
  }

  /// The host sends `settings.set`; the answer goes out as `StdioHost` sends it.
  @discardableResult
  func set(_ settings: P.Settings, id: String = "s1") throws -> [P.HelperMessage] {
    let reply = assembly.session.receive(
      try line(.settingsSet(P.SettingsSetMessage(id: id, settings: settings))))
    sink.send(reply)
    return reply
  }

  func setActions(_ actions: [P.HostAction]) throws {
    sink.send(
      assembly.session.receive(
        try line(.actionsSet(P.ActionsSetMessage(id: "a1", actions: actions)))))
  }

  /// Another app copies `text` and the watcher's next poll sees it.
  func copy(_ text: String) {
    rig.copyText(text)
    rig.poll()
  }

  func openShelf() async -> ShelfModel {
    let shelf = assembly.shelf!
    shelf.dismissNotice()
    shelf.opened()
    await shelf.settle()
    return shelf
  }

  // MARK: settings -> capture

  /// The connection the audit found untested: without it, capture never
  /// starts and nothing is ever stored.
  @Test func theFirstSettingsSetStartsCapture() throws {
    copy("before settings")
    #expect(!rig.pipeline.isCapturing)
    #expect(try rig.storedTexts().isEmpty)

    try set(.defaults)
    copy("after settings")

    #expect(rig.pipeline.isCapturing)
    #expect(try rig.storedTexts() == ["after settings"])
  }

  @Test func pausedSettingsReachCapture() throws {
    try set(rig.settings { $0.paused = true })
    copy("while paused")
    #expect(try rig.storedTexts().isEmpty)
  }

  /// SettingsCheck refuses a size of 0 whole: capture stays off, and
  /// neither the notch, the shelf nor the hotkeys see the settings.
  @Test func aRefusedSettingsSetChangesNothing() throws {
    let calls = registrar.calls
    var bad = rig.settings { $0.clickAction = .copy }
    bad.maxItemSizeMB = 0

    let reply = try set(bad)

    #expect(reply.count == 1)
    if case .eventError(let error) = reply.first {
      #expect(error.code == .badSettings)
    } else {
      Issue.record("expected an error, got \(reply)")
    }
    copy("after a refused set")
    #expect(!rig.pipeline.isCapturing)
    #expect(try rig.storedTexts().isEmpty)
    #expect(notch.screens.isEmpty)
    #expect(registrar.calls == calls)
    #expect(assembly.shelf?.settings.clickAction == .paste)
  }

  @Test func changedSettingsReachTheShelfTheNotchAndTheHotkeys() throws {
    let screens = [P.ScreenSetting(screenId: "screen-1", mode: .pill)]
    try set(
      rig.settings {
        $0.clickAction = .copy
        $0.screens = screens
        $0.shortcuts = P.Shortcuts(openNotch: nil, pasteRecent: nil)
      })

    #expect(assembly.shelf?.settings.clickAction == .copy)
    #expect(notch.screens == [screens])
    #expect(assembly.hotkeys.status == P.ShortcutsStatus(openNotch: .off, pasteRecent: .off))
  }

  /// The status after a settings change goes after the settings answer,
  /// never in the middle of it.
  @Test func theStatusAfterASettingsChangeFollowsTheAnswer() throws {
    _ = assembly.session.start()
    // Capture starts first; its own status (the sweep's count) is not the
    // one this test is about.
    try set(.defaults)
    later.runAll()
    sink.sent = []
    try set(rig.settings { $0.shortcuts = P.Shortcuts(openNotch: nil, pasteRecent: nil) }, id: "s2")
    #expect(sink.statuses.isEmpty)
    #expect(later.work.count == 1)
    later.runAll()
    #expect(sink.statuses.last?.shortcuts == P.ShortcutsStatus(openNotch: .off, pasteRecent: .off))
    if case .settings = sink.sent.first {} else { Issue.record("the answer must go first") }
  }

  // MARK: capture -> status and shelf

  @Test func aStoredCopyRefreshesTheStatusAndTheShelf() async throws {
    _ = assembly.session.start()
    try set(.defaults)
    let shelf = await openShelf()
    #expect(shelf.cards.isEmpty)

    copy("fresh copy")
    await shelf.settle()

    #expect(sink.statuses.last?.clipCount == 1)
    #expect(shelf.cards.map(\.title) == ["fresh copy"])
  }

  @Test func theStatusJoinsCaptureThePasterAndTheHotkeys() throws {
    let status = assembly.status()
    #expect(status.clipCount == 0)
    #expect(
      status.permissions == P.Permissions(accessibility: .granted, screenRecording: .notGranted))
    #expect(status.needsAccessibility == false)
    #expect(status.shortcuts == P.ShortcutsStatus(openNotch: .on, pasteRecent: .on))
    #expect(status.pasteboardAccess != nil)
  }

  /// Failures are logged by step only (AGENTS.md rule 7).
  @Test func aFailedStepIsLoggedByNameOnly() {
    rig.pipeline.onEvent?(.failed(.store))
    rig.pipeline.onEvent?(.stored(1, isNew: true))
    #expect(logs.lines == ["ToteHelper: store step failed"])
  }

  // MARK: drops (R2b)

  /// The notch's drop target hands drops to capture, with the host's rules,
  /// and the shelf hears of the new clip.
  @Test func aDropGoesToCaptureWithTheHostsRulesAndReachesTheShelf() async throws {
    _ = assembly.session.start()
    try set(rig.settings { $0.ignoredApps = ["com.example.vault"] })
    let shelf = await openShelf()
    let taker = try #require(assembly.dropTaker)
    var outcomes: [DropOutcome] = []

    let ignored = taker.take(
      FakeDrop(item: [(.plainText, Data(utf8: "from the vault"))]),
      sourceApp: SourceApp(bundleID: "com.example.vault")
    ) { outcomes.append($0) }
    let accepted = taker.take(
      FakeDrop(item: [(.plainText, Data(utf8: "dropped"))]), sourceApp: nil
    ) { outcomes.append($0) }
    await shelf.settle()

    #expect(!ignored)
    #expect(accepted)
    #expect(try rig.storedTexts() == ["dropped"])
    #expect(outcomes.first == .skipped(.rule(.ignoredApp("com.example.vault"))))
    #expect(shelf.cards.map(\.title) == ["dropped"])
    #expect(sink.statuses.last?.clipCount == 1)
  }

  // MARK: exports

  /// Copies of sent images go at start and after each retention sweep.
  @Test func theStartAndEverySweepRemoveOldExports() throws {
    #expect(folder.sweeps.count == 1)
    // The first settings sweep at once.
    try set(.defaults)
    #expect(folder.sweeps.count == 2)
    try set(rig.settings { $0.retention = .days7 }, id: "s2")
    #expect(folder.sweeps.count == 3)
  }

  // MARK: shelf -> paste and host

  @Test func aHostActionSendsTheClipToTheHostAndClosesTheNotch() async throws {
    try set(.defaults)
    try setActions([P.HostAction(id: "send-to-chat", label: "Send to chat", types: [.any])])
    copy("for the chat")
    let shelf = await openShelf()
    let id = try #require(shelf.cards.first?.id)

    shelf.pick("send-to-chat", on: id)

    let actions = sink.sent.compactMap {
      if case .eventAction(let action) = $0 { action } else { nil }
    }
    #expect(actions.map(\.actionId) == ["send-to-chat"])
    #expect(actions.first?.clip.text == "for the chat")
    #expect(notch.closes == 1)
  }

  /// R1: a host button on a card runs the menu's path: `event.action`
  /// with the clip, then the notch closes. The host's symbols are checked
  /// with the assembly's catalog.
  @Test func aCardButtonSendsTheClipToTheHostAndClosesTheNotch() async throws {
    try set(.defaults)
    try setActions([
      P.HostAction(
        id: "unknown", label: "Unknown", types: [.any], symbol: "tote.no.such.symbol",
        cardButton: true),
      P.HostAction(
        id: "send-to-chat", label: "Send to chat", types: [.any], symbol: "bubble.left",
        cardButton: true),
    ])
    copy("for the chat")
    let shelf = await openShelf()
    let id = try #require(shelf.cards.first?.id)
    #expect(shelf.cardButtons(for: id).map(\.id) == ["send-to-chat"])

    shelf.pressCardButton("send-to-chat", on: id)

    let actions = sink.sent.compactMap {
      if case .eventAction(let action) = $0 { action } else { nil }
    }
    #expect(actions.map(\.actionId) == ["send-to-chat"])
    #expect(actions.first?.clip.text == "for the chat")
    #expect(notch.closes == 1)
  }

  @Test func aClickPastesTheClipAndClosesTheNotch() async throws {
    try set(.defaults)
    copy("paste me")
    let shelf = await openShelf()

    shelf.click(try #require(shelf.cards.first?.id))

    #expect(paste.log.writes == [PasteRecentTests.written("paste me")])
    #expect(notch.closes == 1)
  }

  /// B1: every way to paste from the open shelf (click, Enter, Paste As)
  /// starts while its panel is key. Cmd+V waits for the notch to give key
  /// focus back; sent before, it reaches Tote's panel and macOS beeps.
  @Test(arguments: ["click", "enter", "pasteAs"])
  func aPasteFromTheOpenShelfWaitsForTheNotchToLetGoOfKeyFocus(way: String) async throws {
    try set(.defaults)
    copy("paste me")
    let shelf = await openShelf()
    let id = try #require(shelf.cards.first?.id)
    notch.holdsKeyFocus = true
    paste.log.toteHoldsKeyFocus = true

    switch way {
    case "click": shelf.click(id)
    case "enter":
      shelf.perform(.move(.first))
      shelf.perform(.activate)
    default: shelf.paste(id, as: .uppercase)
    }

    #expect(paste.log.writes.count == 1)
    #expect(notch.closes == 1)
    paste.scheduler.advance(by: Paster.keystrokeDelay * 4)
    #expect(paste.log.keystrokes == 0)
    #expect(!paste.log.entries.contains(.keystrokeIntoTote), "Cmd+V reached Tote's own panel")

    notch.releaseKeyFocus()
    paste.log.toteHoldsKeyFocus = false
    paste.scheduler.advance(by: Paster.keystrokeDelay)
    #expect(paste.log.keystrokes == 1)
    paste.scheduler.advance(by: .seconds(5))
    #expect(sink.errors.isEmpty, "a paste that worked reports nothing")
  }

  /// Ctrl+Cmd+digit while the shelf is open and key waits the same way.
  @Test func theDigitShortcutWhileTheShelfIsKeyWaitsToo() throws {
    try set(.defaults)
    copy("newest")
    notch.holdsKeyFocus = true

    registrar.press(HotkeyControllerTests.ctrlCmdDigit(0x12))
    paste.scheduler.advance(by: Paster.keystrokeDelay * 4)
    #expect(paste.log.keystrokes == 0)

    notch.releaseKeyFocus()
    paste.scheduler.advance(by: Paster.keystrokeDelay)
    #expect(paste.log.keystrokes == 1)
  }

  /// The bounded wait ran out: the helper's log says so, by step only
  /// (AGENTS.md rule 7), and no Cmd+V is sent.
  /// The bounded wait ran out (B1 review round 1, the user's decision): the
  /// clip stays copied, no Cmd+V is sent, the helper's log says so, and the
  /// host gets `event.error` `internal` with a fixed text. Neither holds
  /// the clip (AGENTS.md rule 7).
  @Test func aPasteThatNeverGetsKeyFocusBackIsLoggedAndReported() async throws {
    try set(.defaults)
    copy("secret words")
    let shelf = await openShelf()
    notch.holdsKeyFocus = true

    shelf.click(try #require(shelf.cards.first?.id))
    #expect(sink.errors.isEmpty, "nothing is reported before the limit")
    paste.scheduler.advance(by: .seconds(5))

    #expect(paste.log.keystrokes == 0)
    #expect(paste.log.writes == [PasteRecentTests.written("secret words")])
    #expect(logs.lines == ["ToteHelper: paste: Tote kept key focus; Cmd+V not sent"])
    #expect(!logs.lines.joined().contains("secret"))
    #expect(
      sink.errors == [
        P.ErrorEventMessage(
          code: .internal,
          message: "paste: Cmd+V not sent because Tote kept key focus; the clip is on the clipboard"
        )
      ])
    #expect(!sink.errors.map(\.message).joined().contains("secret"))
  }

  // MARK: hotkeys and tools

  @Test func theShortcutsPasteRecentClipsAndOpenTheNotch() throws {
    try set(.defaults)
    copy("older")
    rig.storeClock.advance(seconds: 1)
    copy("newest")

    registrar.press(HotkeyControllerTests.ctrlCmdDigit(0x12))  // 1: the newest
    registrar.press(HotkeyControllerTests.cmdShiftV)  // the default open shortcut

    #expect(paste.log.writes == [PasteRecentTests.written("newest")])
    #expect(notch.closes == 1)
    #expect(notch.opens == 1)
  }

  @Test func aToolRunsAndItsFailureReachesTheHost() async throws {
    let runner = try #require(toolBox.runner)
    runner.outcome = .failed(.capture)
    let shelf = await openShelf()

    shelf.use(.colorPicker)
    // Woken by the send itself, not by a count of yields (ENV-8 review 1).
    await sink.untilSent { !sink.errors.isEmpty }

    #expect(runner.used == [.colorPicker])
    #expect(sink.errors.map(\.message) == ["tool: could not capture the screen area"])
    runner.close()
    runner.show()
    #expect(notch.closes == 1)
    #expect(notch.opens == 1)
  }

  /// R10: what a tool use came to shows at the top of the shelf; the host
  /// hears only of failures. The message is fixed text (rule 7).
  @Test(arguments: [
    ToolOutcome.noText, .skipped(.paused), .failed(.textRecognition), .storedNotCopied(1),
  ])
  func aToolMessageReachesTheShelf(_ outcome: ToolOutcome) async throws {
    let runner = try #require(toolBox.runner)
    runner.outcome = outcome
    let shelf = await openShelf()

    shelf.use(.textCapture)
    // Woken by the change itself, not by a count of yields (ENV-8).
    await untilObserved { shelf.toolMessage != nil }

    #expect(shelf.toolMessage == ShelfToolMessage(outcome))
    #expect(shelf.toolMessage != nil)
    #expect(sink.errors.map(\.message) == [outcome.errorEvent?.message].compactMap { $0 })
    #expect(logs.lines.isEmpty)

    // It hides by itself after the production 4 s, on the shelf's clock.
    shelfClock.advance(by: ShelfModel.toolMessageDuration - .milliseconds(1))
    #expect(shelf.toolMessage != nil)
    shelfClock.advance(by: .milliseconds(1))
    #expect(shelf.toolMessage == nil)
  }

  @Test func aStoredToolClipClearsAnOldMessage() async throws {
    let runner = try #require(toolBox.runner)
    let shelf = await openShelf()
    shelf.showMessage(for: .noText)
    #expect(shelfClock.pendingCount == 1)
    runner.outcome = .stored(1)

    shelf.use(.colorPicker)
    await untilObserved { shelf.toolMessage == nil }

    #expect(runner.used == [.colorPicker])
    #expect(shelf.toolMessage == nil)
    // The stored clip cleared it and stopped its timer; the clock never
    // moved, so the timer did not do it.
    #expect(shelfClock.pendingCount == 0)
    #expect(shelfClock.now == .zero)
  }

  // MARK: clear history (audit finding 1)

  func clearHistory(id: String = "c1") throws {
    sink.send(
      assembly.session.receive(try line(.historyClear(P.HistoryClearMessage(id: id)))))
  }

  @Test func clearHistoryAnswersWithTheCountAndRefreshesStatusAndShelf() async throws {
    _ = assembly.session.start()
    try set(.defaults)
    copy("one")
    rig.storeClock.advance(seconds: 1)
    copy("two")
    let shelf = await openShelf()
    #expect(shelf.cards.count == 2)
    shelf.togglePin(try #require(shelf.cards.last?.id))
    await shelf.settle()

    try clearHistory()
    await shelf.settle()

    // The answer first, then the status with the new count.
    let answer = try #require(
      sink.sent.firstIndex(of: .historyCleared(P.HistoryClearedMessage(replyTo: "c1", deleted: 1))))
    #expect(
      sink.sent[answer...].contains { $0 == .status(P.StatusMessage(status: assembly.status())) })
    #expect(assembly.status().clipCount == 1)
    #expect(shelf.cards.map(\.title) == ["one"])
  }

  /// Exported image copies and the damaged database copy hold clipboard
  /// history too (chief-of-staff ruling).
  @Test func clearHistoryEmptiesExportsAndTheDamagedCopy() throws {
    try StoreFixtures.withTemporaryFolder { dataDir in
      let damaged = dataDir.appendingPathComponent("damaged", isDirectory: true)
      try FileManager.default.createDirectory(at: damaged, withIntermediateDirectories: true)
      let withDir = Self.assemble(
        store: rig.store, pipeline: rig.pipeline, paste: paste, folder: folder,
        registrar: FakeHotkeyRegistrar(), logs: logs, later: later, toolBox: ToolBox(),
        dataDir: dataDir)
      let sink = FakeSink()
      withDir.output = sink

      sink.send(withDir.session.receive(try line(.historyClear(P.HistoryClearMessage(id: "c2")))))

      #expect(folder.sweeps.last == .distantFuture)
      #expect(!FileManager.default.fileExists(atPath: damaged.path))
      #expect(
        sink.sent.contains(.historyCleared(P.HistoryClearedMessage(replyTo: "c2", deleted: 0))))
    }
  }

  // MARK: shutdown (review round 1, nice-to-have 5)

  /// The host is gone: a text capture selection still on screen must end
  /// with the helper, or it stays with no owner (S15).
  @Test func shutdownStopsTheTools() throws {
    let runner = try #require(toolBox.runner)
    assembly.shutdown()
    #expect(runner.stops == 1)
  }

  // MARK: without a store

  @Test func withoutAStoreTheHelperStillAnswersAndReportsTheProblem() throws {
    let error = P.ErrorEventMessage(code: .internal, message: "the store was damaged")
    let bare = Self.assemble(
      store: nil, pipeline: nil, paste: paste, folder: nil, registrar: FakeHotkeyRegistrar(),
      logs: logs, later: later, toolBox: ToolBox(), storeError: error)
    let sink = FakeSink()
    bare.output = sink

    bare.start()
    let reply = bare.session.receive(
      try line(.settingsSet(P.SettingsSetMessage(id: "s1", settings: .defaults))))
    #expect(reply.count == 1)

    sink.send(bare.session.receive(try line(.historyClear(P.HistoryClearMessage(id: "c9")))))

    #expect(bare.shelf == nil)
    // No store, no drop target: a drag never opens the notch.
    #expect(bare.dropTaker == nil)
    #expect(
      sink.errors == [
        error,
        P.ErrorEventMessage(code: .internal, message: "no clip history is open", replyTo: "c9"),
      ])
    #expect(bare.status().clipCount == 0)
    #expect(bare.status().pasteboardAccess == nil)
  }
}
