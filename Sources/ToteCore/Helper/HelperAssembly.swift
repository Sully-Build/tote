import Foundation

/// What the live helper needs from the notch windows (ToteUI's
/// `NotchWindowController`). Behind a protocol so the assembly is tested
/// without a window (AGENTS.md rule 2). Its key focus gates the paster's
/// Cmd+V (B1).
@MainActor public protocol HelperNotch: KeyFocusHolder {
  /// Closes the open notch, as after a paste (`NotchModel.didPaste`).
  func closeAfterPaste()
  /// Opens the shelf, as the global shortcut does.
  func openFromShortcut()
  /// The host's per-screen choice of notch, pill or off changed.
  func update(screens: [ToteProtocol.ScreenSetting])
}

/// Where the helper's messages to the host go (stdout, `StdioHost`).
@MainActor public protocol HelperMessageSink: AnyObject {
  func send(_ messages: [ToteProtocol.HelperMessage])
}

/// Runs a shelf tool (S15's `ShelfTools`). Behind a protocol so the
/// assembly is tested without the screen.
@MainActor public protocol ShelfToolRunner: AnyObject {
  func use(_ tool: ShelfTool) async -> ToolOutcome?
  /// The helper is exiting: end anything still on screen.
  func stop()
}

extension ShelfTools: ShelfToolRunner {}

/// The live helper, put together (audit finding 5): settings to capture,
/// capture to status and shelf, shelf to paste and host actions, tools and
/// hotkeys. `ToteHelper/main.swift` only builds the real adapters and hands
/// them in, so every connection here is tested with fakes. Before this,
/// about 230 lines of `main.swift` held these connections with no test:
/// removing the line that hands settings to capture left capture off for
/// good, and the gate still passed.
@MainActor public final class HelperAssembly {
  /// The parts the assembly connects. Every system adapter is already
  /// inside them (the pipeline's pasteboard, the paster's keystroke, ...).
  public struct Parts {
    /// Builds the shelf tools: their clips go through the pipeline (rules,
    /// detection, store); `close` and `show` are the notch's.
    public typealias ToolFactory =
      @MainActor (
        _ pipeline: CapturePipeline, _ store: ClipStore,
        _ close: @escaping @MainActor () -> Void, _ show: @escaping @MainActor () -> Void
      ) -> any ShelfToolRunner

    /// The history. `nil` when it could not be opened: then there is no
    /// capture, no shelf and no tools, and the helper still answers the host.
    public var store: ClipStore?
    /// Sent once after hello: the store was damaged and moved aside (S18).
    public var storeError: ToteProtocol.ErrorEventMessage?
    /// Capture over `store`. `nil` exactly when `store` is.
    public var pipeline: CapturePipeline?
    /// The data folder, for Clear history to remove the damaged database
    /// copy in it. `nil`: nothing to remove.
    public var dataDir: URL?
    public var paster: Paster
    /// `<dataDir>/exports/`. `nil` when it could not be made: paste and
    /// copy still work, a host action reports an error.
    public var exportFolder: (any ExportFolder)?
    public var hotkeys: any HotkeyRegistrar
    /// Reads the Accessibility and Screen Recording permissions without
    /// asking for them.
    public var permissions: @MainActor () -> ToteProtocol.Permissions
    /// The app that started the helper (the host), named in the one-time
    /// notice. Its name, never content.
    public var hostName: String?
    /// The SF Symbols this Mac can draw: a host action's card button shows
    /// only with one (item R1).
    public var symbols: any SymbolCatalog
    /// Called only when there is a store. `nil`: no tools.
    public var makeTools: ToolFactory?
    /// Writes one line to the helper's log (stderr). Gets step names only,
    /// never content (AGENTS.md rule 7).
    public var log: @MainActor (String) -> Void
    /// Runs work after the answer now being sent (the main queue in the
    /// helper), so a status sent because of a settings change follows that
    /// answer instead of cutting into it.
    public var afterReply: @MainActor (@escaping @MainActor () -> Void) -> Void
    /// The shelf's clock: the 5 s undo window (R6) and the tool message
    /// (R10). `nil`: real time. Tests pass a fake and move time by hand, so
    /// a slow test on a loaded machine never sees a window end early
    /// (ENV-8).
    public var shelfScheduler: (any NotchScheduler)?
    /// The hold the pipeline's OCR worker waits on (R14c rule A): the
    /// shelf opens and closes it with the notch. `nil`: OCR never waits.
    public var ocrHold: OCRHold?

    public init(
      store: ClipStore?, storeError: ToteProtocol.ErrorEventMessage? = nil,
      pipeline: CapturePipeline?, dataDir: URL?, paster: Paster,
      exportFolder: (any ExportFolder)?,
      hotkeys: any HotkeyRegistrar,
      permissions: @escaping @MainActor () -> ToteProtocol.Permissions,
      hostName: String? = nil,
      symbols: any SymbolCatalog = SystemSymbolCatalog(),
      makeTools: ToolFactory? = nil,
      log: @escaping @MainActor (String) -> Void,
      afterReply: @escaping @MainActor (@escaping @MainActor () -> Void) -> Void = { work in
        DispatchQueue.main.async { MainActor.assumeIsolated { work() } }
      },
      shelfScheduler: (any NotchScheduler)? = nil,
      ocrHold: OCRHold? = nil
    ) {
      self.store = store
      self.storeError = storeError
      self.pipeline = pipeline
      self.dataDir = dataDir
      self.paster = paster
      self.exportFolder = exportFolder
      self.hotkeys = hotkeys
      self.permissions = permissions
      self.hostName = hostName
      self.symbols = symbols
      self.makeTools = makeTools
      self.log = log
      self.afterReply = afterReply
      self.shelfScheduler = shelfScheduler
      self.ocrHold = ocrHold
    }
  }

  /// The shelf over the store. `nil` without a store (an empty notch).
  public let shelf: ShelfModel?
  /// The notch windows. Set before `start`; until then nothing closes or
  /// opens. The paster waits on their key focus before Cmd+V (B1).
  public weak var notch: (any HelperNotch)? {
    didSet { parts.paster.keyFocus = notch }
  }
  /// What the notch's drop target hands drops to (R2b): capture, so a drop
  /// meets the host's rules like a copy. `nil` without a store; the notch
  /// then never opens for a drag.
  public var dropTaker: (any DropTaker)? { parts.pipeline }
  /// Where messages go. Set before `start`.
  public weak var output: (any HelperMessageSink)?

  private let parts: Parts
  private let exporter: HostClipExporter?
  private var tools: (any ShelfToolRunner)?
  private lazy var handler: ShelfActionHandler? = parts.store.map { store in
    ShelfActionHandler(
      store: store, paster: parts.paster, exporter: exporter,
      send: { [unowned self] in self.output?.send($0) },
      finishPaste: { [unowned self] in self.finish($0) },
      closeNotch: { [unowned self] in self.notch?.closeAfterPaste() },
      useTool: { [unowned self] in self.use($0) })
  }

  /// The global shortcuts (S8).
  public private(set) lazy var hotkeys = HotkeyController(registrar: parts.hotkeys) {
    [unowned self] command in self.run(command)
  }

  /// The protocol side. `StdioHost` feeds it the host's lines.
  public private(set) lazy var session = HelperSession(status: { [unowned self] in
    MainActor.assumeIsolated { self.status() }
  })

  public init(_ parts: Parts) {
    self.parts = parts
    let exporter = parts.exportFolder.flatMap { folder in
      parts.store.map { HostClipExporter(store: $0, folder: folder) }
    }
    self.exporter = exporter
    // R6: the shelf deletes through the store and removes the clip's
    // exports when the undo window ends.
    shelf = parts.store.map { store in
      ShelfModel(
        source: StoreShelfSource(store: store),
        deleter: StoreClipDeleter(store: store, exporter: exporter),
        scheduler: parts.shelfScheduler)
    }
    // R14c rule A: background OCR waits while the notch is open.
    shelf?.ocrHold = parts.ocrHold
    if let shelf, let store = parts.store {
      shelf.offerFirstRunNotice(ledger: StoreNoticeLedger(store: store), hostName: parts.hostName)
    }
    if let makeTools = parts.makeTools, let pipeline = parts.pipeline, let store = parts.store {
      // The same close as after a paste or a host action.
      tools = makeTools(
        pipeline, store, { [unowned self] in self.notch?.closeAfterPaste() },
        { [unowned self] in self.notch?.openFromShortcut() })
    }
    // Copies of sent images go after about a day: at start, and after each
    // retention sweep (not only on the next image sent).
    exporter?.removeOldExports()
    // R6: a delete whose undo window never ended (a crash) left the
    // clip's exports; its blobs go at the first sweep, as orphans.
    exporter?.removeExportsOfDeletedClips()
    // B1: the clip stays copied and no Cmd+V went out. The log and the
    // host get the step only, never the clip (AGENTS.md rule 7).
    parts.paster.onKeystrokeSkipped = { [unowned self] in
      self.parts.log("ToteHelper: paste: Tote kept key focus; Cmd+V not sent")
      self.output?.send([.eventError(Paster.keystrokeSkippedError)])
    }
    connectPipeline()
    connectSession()
    shelf?.onAction = { [unowned self] in self.handler?.handle($0) }
    hotkeys.apply(session.settings.shortcutsInForce)
  }

  /// Call once the host has `hello` and the first status: sends what went
  /// wrong while opening the store, if anything.
  ///
  /// Then the one-time wipe of an older history runs on the pipeline
  /// worker (R6 review round 1): a VACUUM of a large file can take seconds,
  /// and the host stops a helper that sends no hello within 10 s.
  public func start() {
    if let error = parts.storeError { output?.send([.eventError(error)]) }
    parts.pipeline?.wipeFreedPages()
  }

  /// The host is gone and the helper exits (`StdioHost.onExit`): a text
  /// capture selection still on screen ends with it (S15), or it would stay
  /// with no owner.
  ///
  /// A delete still in its undo window is final now (R6): its files go
  /// before the helper exits.
  public func shutdown() {
    shelf?.finishUndoNow()
    tools?.stop()
  }

  /// Sends the status if it changed since the last one sent.
  public func refreshStatus() {
    output?.send(session.refreshStatus())
  }

  /// The status the host sees. Clip count and pasteboard access come from
  /// capture; without it (no store) the count is 0 and `pasteboardAccess`
  /// is absent, as this helper does not watch the clipboard.
  func status() -> ToteProtocol.Status {
    let permissions = parts.permissions()
    var status =
      parts.pipeline?.status(permissions: permissions)
      ?? ToteProtocol.Status(clipCount: 0, permissions: permissions)
    status.needsAccessibility = parts.paster.needsAccessibility
    status.shortcuts = hotkeys.status
    return status
  }

  // MARK: - Connections

  private func connectPipeline() {
    guard let pipeline = parts.pipeline else { return }
    // A new clip or a sweep: send the count now, not at the next 2 s tick,
    // and show the shelf the new history (a closed shelf only marks it
    // stale, audit finding 4).
    pipeline.onChange = { [unowned self] in
      self.refreshStatus()
      self.shelf?.refresh()
    }
    // R6: a delete or an undo in the shelf changes the count the host sees.
    shelf?.onHistoryChange = { [weak pipeline] in pipeline?.recount() }
    pipeline.onEvent = { [unowned self] event in
      // Failures only, and only the step: never content, never a
      // screenshot's file name (AGENTS.md rule 7).
      if case .failed(let step) = event { self.parts.log("ToteHelper: \(step) step failed") }
      self.exporter?.removeOldExports(after: event)
    }
  }

  private func connectSession() {
    if let pipeline = parts.pipeline {
      // W1: every accepted settings.set, also an unchanged one (the first
      // one starts capture), and the host's pasteboard access request (S17).
      session.onSettingsReceived = { settings in
        MainActor.assumeIsolated { pipeline.apply(settings) }
      }
      session.onPasteboardRequestAccess = { request in
        MainActor.assumeIsolated { pipeline.answer(request) }
      }
      session.onClearHistory = { [unowned self] request in
        MainActor.assumeIsolated { self.clearHistory(pipeline, replyTo: request.id) }
      }
    }
    // R5: the host's default categories go into the history.
    if let store = parts.store {
      session.onDefaultCategories = { [unowned self] request in
        MainActor.assumeIsolated { self.addDefaultCategories(request, to: store) }
      }
    }
    // S16: the host's actions and look reach the shelf.
    session.onActionsChange = { [unowned self] actions in
      MainActor.assumeIsolated {
        self.shelf?.hostActions = ShelfHostAction.list(actions, symbols: self.parts.symbols)
      }
    }
    session.onSettingsChange = { [unowned self] settings in
      MainActor.assumeIsolated { self.apply(settings) }
    }
  }

  /// A change in settings, other than capture rules and retention (those go
  /// to the pipeline through `onSettingsReceived`).
  private func apply(_ settings: ToteProtocol.Settings) {
    shelf?.settings = ShelfSettings(settings)
    shelf?.theme = HostTheme(settings.theme)
    notch?.update(screens: settings.screens)
    hotkeys.apply(settings.shortcutsInForce)
    // A clash shows in status at once, after the settings answer.
    parts.afterReply { [weak self] in self?.refreshStatus() }
  }

  /// Clear history (DESIGN.md decision 24, audit finding 1): the clips
  /// that are not pinned or favourite, then every exported image copy and
  /// the damaged database copy, which hold clipboard history too. The
  /// answer goes first; the pipeline then sends the new count and refreshes
  /// the shelf (`onChange`).
  private func clearHistory(_ pipeline: CapturePipeline, replyTo id: String) {
    // R6: the history is going; a delete waiting for Undo is final too.
    shelf?.finishUndo()
    let folder = parts.exportFolder
    let dataDir = parts.dataDir
    pipeline.clearHistory(
      also: {
        try? folder?.removeFiles(olderThan: .distantFuture)
        if let dataDir { try? ClipStore.removeDamagedCopy(in: dataDir) }
      },
      then: { [weak self] deleted in
        guard let deleted else {
          self?.output?.send([
            .eventError(
              ToteProtocol.ErrorEventMessage(
                code: .internal, message: "clear history: could not delete the clips",
                replyTo: id))
          ])
          return
        }
        self?.output?.send([
          .historyCleared(ToteProtocol.HistoryClearedMessage(replyTo: id, deleted: deleted))
        ])
      })
  }

  /// The host's default categories (R5). A few rows in one short write,
  /// once per helper start, so it runs here on the main actor and answers
  /// at once. The log and the error name the step only, never a name.
  private func addDefaultCategories(
    _ request: ToteProtocol.DefaultCategoriesSetMessage, to store: ClipStore
  ) -> ToteProtocol.HelperMessage {
    do {
      let added = try store.addDefaultCategories(request.categories.map(HostDefaultCategory.init))
      if !added.isEmpty { shelf?.refresh() }
      return .defaultCategories(
        ToteProtocol.DefaultCategoriesMessage(replyTo: request.id, added: added))
    } catch {
      parts.log("ToteHelper: default categories step failed")
      return .eventError(
        ToteProtocol.ErrorEventMessage(
          code: .internal, message: "default categories: could not save", replyTo: request.id))
    }
  }

  /// After every paste or copy from history: close the notch, tell the host
  /// about a failure, and send the new status (needsAccessibility) now
  /// rather than at the next 2 s refresh.
  private func finish(_ result: PasteResult) {
    if result.closesNotch { notch?.closeAfterPaste() }
    if let error = result.errorEvent { output?.send([.eventError(error)]) }
    refreshStatus()
  }

  private func run(_ command: HotkeyCommand) {
    switch command {
    case .openNotch:
      notch?.openFromShortcut()
    case .pasteRecent(let index):
      guard let store = parts.store else { return finish(.readFailed) }
      finish(parts.paster.pasteRecent(index: index, from: store))
    }
  }

  /// The shelf's colour picker and text capture. What the use came to
  /// shows at the top of the shelf (R10); a failure also reaches the host
  /// as `event.error` with a fixed text; status is sent again at once,
  /// since text capture may have asked for Screen Recording.
  private func use(_ tool: ShelfTool) {
    guard let tools else { return }
    Task { @MainActor [weak self] in
      guard let outcome = await tools.use(tool), let self else { return }
      self.shelf?.showMessage(for: outcome)
      if let error = outcome.errorEvent { self.output?.send([.eventError(error)]) }
      self.refreshStatus()
    }
  }
}
