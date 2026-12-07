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
    shelf = ShelfModel(
      source: StoreShelfSource(store: store),
      deleter: StoreClipDeleter(store: store, exporter: nil))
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
  // Real adapters only. Every connection between them (settings to
  // capture, capture to status and shelf, shelf to paste and the host,
  // hotkeys, tools) is in ToteCore's `HelperAssembly`, tested with fakes.

  // The clip history. A damaged database file is moved aside and a new
  // history starts (S18); the host hears of it once, after hello.
  let opened = try? ClipStore.openRecoveringDamage(
    dataDir: URL(fileURLWithPath: dataDir, isDirectory: true))
  let store = opened?.store
  if store == nil {
    FileHandle.standardError.write(Data("ToteHelper: cannot open the store in \(dataDir)\n".utf8))
  } else if opened?.recoveredFromDamage == true {
    FileHandle.standardError.write(
      Data("ToteHelper: the store was damaged; moved it to \(dataDir)/damaged\n".utf8))
  }

  // Building these reads nothing. Vision runs only when an image clip waits
  // for OCR, one read at a time across the helper (`VisionGate.shared`).
  // The screenshot folder (often the Desktop, which macOS guards with a
  // prompt) is read once at the host's first settings.set when
  // `screenshotHistory` is on (the default), so the prompt shows at start
  // (R11). That read runs on its own queue: it can wait while the prompt is
  // open. Nothing is read from the clipboard until the first settings.set.
  let screenshotSources = ScreenshotSources(
    settings: SystemScreenshotSettings(), fileSystem: SystemScreenshotFileSystem(),
    events: FSEventsFolderEventSource(), files: SystemScreenshotFileReader(),
    access: SystemScreenshotFolderProbe(),
    accessWorker: SerialQueueWorker(label: "tote.screenshot-access"),
    home: FileManager.default.homeDirectoryForCurrentUser)
  // R14c rule A: background OCR reads only while the notch is closed; the
  // shelf opens and closes this hold.
  let ocrHold = OCRHold()
  let pipeline = store.map { store in
    CapturePipeline(
      pasteboard: SystemPasteboard(.general), frontmost: SystemFrontmostApp(),
      clock: SystemCaptureClock(), ticker: MainRunLoopTicker(), store: store,
      worker: SerialQueueWorker(), sweepTicker: MainRunLoopTicker(),
      ocr: BackgroundOCR(worker: OCRWorker.live(store: store, hold: ocrHold)),
      screenshots: screenshotSources)
  }
  let paster = Paster(
    pasteboard: SystemPasteboard(.general), keystroke: CGEventPasteKeystroke(),
    accessibility: SystemAccessibility(), scheduler: TaskNotchScheduler())
  let exportFolder = try? DiskExportFolder(
    folder: URL(fileURLWithPath: dataDir, isDirectory: true).appendingPathComponent(
      "exports", isDirectory: true))
  // A picture of the screen left by a helper that was killed mid-capture
  // is removed now (off the main thread: the temp folder can be large).
  DispatchQueue.global(qos: .utility).async {
    TextCaptureLeftovers.remove(in: FileManager.default.temporaryDirectory, now: Date())
  }
  // Nothing touches the screen or the Screen Recording permission until the
  // user clicks a tool.
  let areaCapture = SystemScreenAreaCapture()

  let assembly = HelperAssembly(
    HelperAssembly.Parts(
      store: store, storeError: opened?.errorEvent, pipeline: pipeline,
      dataDir: URL(fileURLWithPath: dataDir, isDirectory: true), paster: paster,
      exportFolder: exportFolder, hotkeys: CarbonHotkeyRegistrar(),
      permissions: HelperStatus.permissions,
      // The app that started the helper is the host (Sully).
      hostName: NSRunningApplication(processIdentifier: getppid())?.localizedName,
      symbols: SystemSymbolCatalog(),
      makeTools: { pipeline, store, close, show in
        ShelfTools(
          sink: pipeline, frontmost: SystemFrontmostApp(), clock: SystemCaptureClock(),
          colorSampler: SystemColorSampler(), screenRecording: SystemScreenRecordingAccess(),
          askLedger: StoreScreenRecordingAskLedger(store: store), areaCapture: areaCapture,
          // R10: a tool's result goes on the clipboard too, as Tote's own
          // write, so the watcher does not store it again.
          pasteboard: SystemPasteboard(.general), closeShelf: close, showShelf: show)
      },
      log: { FileHandle.standardError.write(Data(($0 + "\n").utf8)) }, ocrHold: ocrHold))

  // Cards drag out of the live shelf (S13) from the same store. Files,
  // images and text dragged in go to capture (R2b); the app in front at the
  // drop is named as their source.
  let notch = NotchWindowController(
    settings: NotchScreenSettings(screens: ToteProtocol.Settings.defaults.screens),
    shelf: assembly.shelf,
    resources: assembly.shelf == nil ? nil : .live(dragSource: store.map(StoreDragSource.init)),
    dropTaker: assembly.dropTaker, frontmost: SystemFrontmostApp())
  assembly.notch = notch

  let host = StdioHost(session: assembly.session)
  StdioHost.current = host
  assembly.output = host
  // S15: a crosshair still on screen ends with the helper.
  host.onExit = { assembly.shutdown() }
  host.start()
  assembly.start()
  notch.start()
  // Permissions change outside the helper (the user grants one in System
  // Settings) and nothing tells us, so the status is read again every 2 s and
  // sent only when it changed.
  Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { _ in
    MainActor.assumeIsolated { assembly.refreshStatus() }
  }
  app.run()
}
