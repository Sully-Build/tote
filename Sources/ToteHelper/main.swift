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
  // `--notch-demo` shows the notch on every screen with no clips, so a person
  // can run the S9 manual checklist on real hardware:
  //   swift run ToteHelper --notch-demo
  // It never activates the app and never takes focus until the shelf opens.
  // Quit with Ctrl+C in the terminal. The host never passes this flag.
  let app = NSApplication.shared
  app.setActivationPolicy(.accessory)
  let controller = NotchWindowController()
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

  // MARK: W1 capture pipeline (begin)
  // Clipboard capture -> rules -> detection -> store. Every decision is in
  // ToteCore's `CapturePipeline`; this block only builds the real adapters.
  // Nothing is read until the host's first settings.set (the host may have
  // saved `paused: true`), and the retention sweep waits for them too.
  // Merge note: S8 also opens the store here. Keep one `ClipStore` instance
  // and pass it to both the pipeline and the paster.
  let store = try? ClipStore(dataDir: URL(fileURLWithPath: dataDir, isDirectory: true))
  if store == nil {
    // Path only; it is the host's choice, not clipboard content.
    FileHandle.standardError.write(Data("ToteHelper: cannot open the store in \(dataDir)\n".utf8))
  }
  let pipeline = store.map { store in
    CapturePipeline(
      pasteboard: SystemPasteboard(.general), frontmost: SystemFrontmostApp(),
      clock: SystemCaptureClock(), ticker: MainRunLoopTicker(), store: store,
      worker: SerialQueueWorker(), sweepTicker: MainRunLoopTicker())
  }
  let session = HelperSession(status: {
    MainActor.assumeIsolated { HelperStatus.live(pipeline: pipeline) }
  })
  if let pipeline {
    session.onSettingsReceived = { settings in
      MainActor.assumeIsolated { pipeline.apply(settings) }
    }
    session.onPasteboardRequestAccess = { request in
      MainActor.assumeIsolated { pipeline.answer(request) }
    }
    // A new clip or a sweep: send the count now, not at the next 2 s tick.
    pipeline.onChange = { StdioHost.current?.refreshStatus() }
    pipeline.onEvent = { event in
      // Failures only, and only the step: never content (AGENTS.md rule 7).
      if case .failed(let step) = event {
        FileHandle.standardError.write(Data("ToteHelper: \(step) step failed\n".utf8))
      }
    }
  }
  // MARK: W1 capture pipeline (end)

  let notch = NotchWindowController(
    settings: NotchScreenSettings(screens: session.settings.screens))
  session.onSettingsChange = { settings in
    notch.update(settings: NotchScreenSettings(screens: settings.screens))
  }
  let host = StdioHost(session: session)
  StdioHost.current = host
  host.start()
  notch.start()
  // Permissions change outside the helper (the user grants one in System
  // Settings) and nothing tells us, so the status is read again every 2 s and
  // sent only when it changed.
  Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { _ in
    MainActor.assumeIsolated { host.refreshStatus() }
  }
  app.run()
}
