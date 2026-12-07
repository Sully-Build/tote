// The helper executable. The host starts it as a child process
// (`ToteHelper.app/Contents/MacOS/ToteHelper --data-dir <path>`) and talks to
// it over stdio (protocol/tote.schema.json). It is an accessory app: no Dock
// icon, never takes focus from the app in front (AGENTS.md rule 5).
import AppKit
import ToteCore
import ToteUI

let launch: HelperLaunch
do {
  launch = try HelperLaunch.parse(Array(CommandLine.arguments.dropFirst()))
} catch {
  FileHandle.standardError.write(Data("ToteHelper: \(error)\n".utf8))
  exit(64)  // EX_USAGE
}

switch launch {
case .notchDemo:
  // `--notch-demo` shows the notch on every screen with a shelf of sample
  // clips from a new temp store, so a person can run the S9 and S10 manual
  // checklists on real hardware:
  //   swift run ToteHelper --notch-demo
  // It never activates the app and never takes focus until the shelf opens.
  // Paste and copy are only printed (clip id, no content); the demo never
  // touches the clipboard. Quit with Ctrl+C in the terminal. The host never
  // passes this flag.
  let app = NSApplication.shared
  app.setActivationPolicy(.accessory)
  let shelf: ShelfModel?
  // Cards drag out of the demo shelf too (S13), from the same temp store.
  var dragSource: StoreDragSource?
  do {
    let store = try DemoShelf.makeStore()
    shelf = ShelfModel(source: StoreShelfSource(store: store))
    dragSource = StoreDragSource(store: store)
  } catch {
    FileHandle.standardError.write(Data("ToteHelper: demo store failed, empty notch\n".utf8))
    shelf = nil
  }
  shelf?.onAction = { action in
    FileHandle.standardError.write(Data("ToteHelper demo: \(action)\n".utf8))
  }
  // S16: sample host actions and the one-time notice (shown on every demo
  // run, so a person can check it), as a host like Sully would set them.
  shelf?.hostActions = DemoShelf.hostActions
  shelf?.offerFirstRunNotice(ledger: DemoShelf.UnseenLedger(), hostName: "the demo")
  let controller = NotchWindowController(
    shelf: shelf, resources: .live(dragSource: dragSource))
  controller.start()
  app.run()

case .run(let dataDir, let headless):
  do {
    try FileManager.default.createDirectory(
      atPath: dataDir, withIntermediateDirectories: true)
  } catch {
    // Log the path only; it is the host's choice, not clipboard content.
    FileHandle.standardError.write(Data("ToteHelper: cannot create data dir \(dataDir)\n".utf8))
    exit(73)  // EX_CANTCREAT
  }

  if headless {
    // No AppKit, no pasteboard, no permission reads: only the protocol.
    let session = HelperSession(status: { HelperStatus.headless })
    let host = StdioHost(session: session)
    StdioHost.current = host
    host.start()
    dispatchMain()
  }

  let app = NSApplication.shared
  app.setActivationPolicy(.accessory)
  // The clip history, opened here for Ctrl+Cmd+digit (S8). The slice that
  // wires capture into the helper should store into this same instance.
  // A damaged database file is moved aside and a new history starts (S18);
  // the host hears of it once, after hello.
  let opened = try? ClipStore.openRecoveringDamage(
    dataDir: URL(fileURLWithPath: dataDir, isDirectory: true))
  let store = opened?.store
  if store == nil {
    FileHandle.standardError.write(Data("ToteHelper: cannot open the store in \(dataDir)\n".utf8))
  } else if opened?.recoveredFromDamage == true {
    FileHandle.standardError.write(
      Data("ToteHelper: the store was damaged; moved it to \(dataDir)/damaged\n".utf8))
  }

  // MARK: W2 OCR and screenshot history (begin)
  // Real adapters only; every decision is in ToteCore (`CapturePipeline`,
  // `OCRWorker`, `VisionGate`). Building them reads nothing. Vision runs only
  // when an image clip waits for OCR, one read at a time across the helper
  // (`VisionGate.shared`). The screenshot folder (often the Desktop, which
  // macOS guards with a prompt) is touched only after the host turns
  // `screenshotHistory` on; it is off by default (questions.md Q10).
  func makeOCR(_ store: ClipStore) -> BackgroundOCR {
    BackgroundOCR(worker: OCRWorker(store: store, recognizer: VisionTextRecognizer()))
  }
  let screenshotSources = ScreenshotSources(
    settings: SystemScreenshotSettings(), fileSystem: SystemScreenshotFileSystem(),
    events: FSEventsFolderEventSource(), files: SystemScreenshotFileReader(),
    home: FileManager.default.homeDirectoryForCurrentUser)
  // MARK: W2 OCR and screenshot history (end)

  // MARK: W1 capture pipeline (begin)
  // Clipboard capture -> rules -> detection -> store, into S8's `store`
  // above (one instance). Every decision is in ToteCore's `CapturePipeline`;
  // this block only builds the real adapters. Nothing is read until the
  // host's first settings.set (the host may have saved `paused: true`), and
  // the retention sweep waits for them too. Without a store, no capture.
  let pipeline = store.map { store in
    CapturePipeline(
      pasteboard: SystemPasteboard(.general), frontmost: SystemFrontmostApp(),
      clock: SystemCaptureClock(), ticker: MainRunLoopTicker(), store: store,
      worker: SerialQueueWorker(), sweepTicker: MainRunLoopTicker(),
      ocr: makeOCR(store), screenshots: screenshotSources)
  }
  // A new clip or a sweep: send the count now, not at the next 2 s tick.
  pipeline?.onChange = { StdioHost.current?.refreshStatus() }
  pipeline?.onEvent = { event in
    // Failures only, and only the step: never content, never a screenshot's
    // file name (AGENTS.md rule 7).
    if case .failed(let step) = event {
      FileHandle.standardError.write(Data("ToteHelper: \(step) step failed\n".utf8))
    }
  }
  // MARK: W1 capture pipeline (end)

  let paster = Paster(
    pasteboard: SystemPasteboard(.general), keystroke: CGEventPasteKeystroke(),
    accessibility: SystemAccessibility(), scheduler: TaskNotchScheduler())
  // MARK: S16 shelf and host actions (begin)
  // The shelf over the live store (S10's seam), the one-time notice, and
  // the host's actions and theme. Every decision is in ToteCore
  // (`ShelfModel`, `ShelfActionHandler`, `HostClipExporter`); this block
  // only connects them. Without a store there is no shelf (empty notch).
  let shelf = store.map { ShelfModel(source: StoreShelfSource(store: $0)) }
  if let shelf, let store {
    // The app that started the helper is the host (Sully); the notice
    // names it as the place to turn Tote off. Its name, not content.
    let hostName = NSRunningApplication(processIdentifier: getppid())?.localizedName
    shelf.offerFirstRunNotice(ledger: StoreNoticeLedger(store: store), hostName: hostName)
  }
  let exportFolder = try? DiskExportFolder(
    folder: URL(fileURLWithPath: dataDir, isDirectory: true).appendingPathComponent(
      "exports", isDirectory: true))
  // MARK: S16 shelf and host actions (end)

  // Cards drag out of the live shelf (S13) from the same store.
  let notch = NotchWindowController(
    settings: NotchScreenSettings(screens: ToteProtocol.Settings.defaults.screens), shelf: shelf,
    resources: shelf == nil ? nil : .live(dragSource: store.map(StoreDragSource.init)))

  /// After every paste or copy from history: close the notch, tell the
  /// host about a failure, and send the new status (needsAccessibility) now
  /// rather than at the next 2 s refresh.
  func finish(_ result: PasteResult) {
    if result.closesNotch { notch.model.didPaste() }
    if let error = result.errorEvent { StdioHost.current?.send([.eventError(error)]) }
    StdioHost.current?.refreshStatus()
  }

  // MARK: S15 shelf tools (begin)
  // Colour picker and text capture. Every decision is in ToteCore's
  // `ShelfTools`; this block only builds the real adapters. Nothing here
  // touches the screen or the Screen Recording permission until the user
  // clicks a tool. Text capture reads through `VisionGate.shared`, so it
  // never runs Vision next to the background OCR worker. Tool clips go
  // through the pipeline (rules, detection, store); without one, no tools.
  // A picture of the screen left by a helper that was killed mid-capture
  // is removed now (off the main thread: the temp folder can be large).
  DispatchQueue.global(qos: .utility).async {
    TextCaptureLeftovers.remove(in: FileManager.default.temporaryDirectory, now: Date())
  }
  let areaCapture = SystemScreenAreaCapture()
  let tools = pipeline.flatMap { pipeline in
    store.map { store in
      ShelfTools(
        sink: pipeline, frontmost: SystemFrontmostApp(), clock: SystemCaptureClock(),
        colorSampler: SystemColorSampler(), screenRecording: SystemScreenRecordingAccess(),
        askLedger: StoreScreenRecordingAskLedger(store: store), areaCapture: areaCapture,
        // The same close as after a paste or a host action.
        closeShelf: { notch.model.didPaste() }, showShelf: { notch.openFromShortcut() })
    }
  }
  /// The shelf's `.tool(.colorPicker)` and `.tool(.textCapture)` go here
  /// (the shelf's action handler routes them). A failure reaches the host as
  /// `event.error` with a fixed text; status is sent again at once, since
  /// text capture may have asked for Screen Recording.
  func useTool(_ tool: ShelfTool) {
    guard let tools else { return }
    Task { @MainActor in
      guard let outcome = await tools.use(tool) else { return }
      if let error = outcome.errorEvent { StdioHost.current?.send([.eventError(error)]) }
      StdioHost.current?.refreshStatus()
    }
  }
  // MARK: S15 shelf tools (end)

  // MARK: S16 shelf actions (begin)
  // Without an exports folder, paste and copy still work; only a host
  // action reports an error (ShelfActionHandler).
  let exporter = exportFolder.flatMap { folder in
    store.map { HostClipExporter(store: $0, folder: folder) }
  }
  // Copies of sent images go after about a day: at start, and after each
  // retention sweep (not only on the next image sent).
  exporter?.removeOldExports()
  if let exporter {
    let logEvent = pipeline?.onEvent
    pipeline?.onEvent = { event in
      logEvent?(event)
      exporter.removeOldExports(after: event)
    }
  }
  if let shelf, let store {
    let handler = ShelfActionHandler(
      store: store, paster: paster, exporter: exporter,
      send: { StdioHost.current?.send($0) }, finishPaste: finish,
      closeNotch: { notch.model.didPaste() }, useTool: useTool)
    shelf.onAction = { handler.handle($0) }
  }
  // A new clip or a sweep changes what the shelf shows.
  if let shelf {
    pipeline?.onChange = {
      StdioHost.current?.refreshStatus()
      shelf.refresh()
    }
  }
  // MARK: S16 shelf actions (end)

  let hotkeys = HotkeyController(registrar: CarbonHotkeyRegistrar()) { command in
    switch command {
    case .openNotch:
      notch.openFromShortcut()
    case .pasteRecent(let index):
      guard let store else { return finish(.readFailed) }
      finish(paster.pasteRecent(index: index, from: store))
    }
  }

  let session = HelperSession(status: {
    MainActor.assumeIsolated {
      HelperStatus.live(paster: paster, hotkeys: hotkeys, pipeline: pipeline)
    }
  })
  if let pipeline {
    // W1: every accepted settings.set, also an unchanged one (the first one
    // starts capture), and the host's pasteboard access request (S17).
    session.onSettingsReceived = { settings in
      MainActor.assumeIsolated { pipeline.apply(settings) }
    }
    session.onPasteboardRequestAccess = { request in
      MainActor.assumeIsolated { pipeline.answer(request) }
    }
  }
  hotkeys.apply(session.settings.shortcutsInForce)
  // S16: the host's actions and look reach the shelf.
  session.onActionsChange = { actions in
    MainActor.assumeIsolated { shelf?.hostActions = ShelfHostAction.list(actions) }
  }
  session.onSettingsChange = { settings in
    shelf?.settings = ShelfSettings(settings)
    shelf?.theme = HostTheme(settings.theme)
    notch.update(settings: NotchScreenSettings(screens: settings.screens))
    hotkeys.apply(settings.shortcutsInForce)
    // A clash shows in status at once. Sent after the settings answer, not
    // in the middle of it.
    DispatchQueue.main.async { StdioHost.current?.refreshStatus() }
    // Capture rules and retention: `session.onSettingsReceived` above (W1).
  }
  let host = StdioHost(session: session)
  StdioHost.current = host
  // S15: a crosshair still on screen ends with the helper.
  host.onExit = { areaCapture.stop() }
  host.start()
  if let event = opened?.errorEvent { host.send([.eventError(event)]) }
  notch.start()
  // Permissions change outside the helper (the user grants one in System
  // Settings) and nothing tells us, so the status is read again every 2 s and
  // sent only when it changed.
  Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { _ in
    MainActor.assumeIsolated { host.refreshStatus() }
  }
  app.run()
}
