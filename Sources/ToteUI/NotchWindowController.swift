import AppKit
import SwiftUI
import ToteCore

/// Puts the notch on screen: one `NotchPanel` per placement, mouse monitors
/// that feed `NotchModel`, and a rebuild on every screen change.
///
/// Thin on purpose. It turns AppKit input into model calls and model state
/// into panel flags; every decision is in `NotchModel` and has tests. What
/// it does itself (monitors, key focus, real screens) is on the manual
/// checklist, because no test may touch the real screen or mouse.
@MainActor public final class NotchWindowController {
  public let model: NotchModel
  /// The shelf shown inside the open notch. `nil` shows an empty notch
  /// (the S9 demo). One shelf serves every screen: only one is open.
  public let shelf: ShelfModel?
  private let resources: ShelfResources?
  public private(set) var settings: NotchScreenSettings
  private var panels: [ScreenID: NotchPanel] = [:]
  /// The preview panel under each screen's shelf (S11). A separate window,
  /// as DESIGN.md section 3 asks; always ordered in and transparent, so the
  /// preview can animate in and out without ordering a window.
  private var previewPanels: [ScreenID: NotchPanel] = [:]
  /// Screens whose shelf was open at the last check, to tell the shelf
  /// when it opens.
  private var openScreens: Set<ScreenID> = []
  private var monitors: [Any] = []
  private var screenObserver: NSObjectProtocol?
  private var resignKeyObserver: NSObjectProtocol?
  /// Pastes waiting for Tote to give key focus back (B1, `KeyFocusHolder`).
  private let keyFocusWaiters = KeyFocusWaiters()
  private var running = false

  public init(
    model: NotchModel = NotchModel(scheduler: TaskNotchScheduler()),
    settings: NotchScreenSettings = NotchScreenSettings(),
    shelf: ShelfModel? = nil,
    resources: ShelfResources? = nil
  ) {
    self.model = model
    self.settings = settings
    self.shelf = shelf
    self.resources = shelf == nil ? nil : (resources ?? .live())
  }

  /// Shows the notch on every screen and starts listening. Does not
  /// activate the app or take focus.
  public func start() {
    guard !running else { return }
    running = true
    rebuild()
    installMonitors()
    screenObserver = NotificationCenter.default.addObserver(
      forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main
    ) { [weak self] _ in
      MainActor.assumeIsolated { self?.rebuild() }
    }
    // Key focus can leave a panel without a model change (the user clicks
    // into another app's window). Checked on the next turn, after AppKit
    // has picked the new key window.
    resignKeyObserver = NotificationCenter.default.addObserver(
      forName: NSWindow.didResignKeyNotification, object: nil, queue: .main
    ) { [weak self] _ in
      DispatchQueue.main.async {
        MainActor.assumeIsolated { self?.checkKeyFocusReleased() }
      }
    }
    observeModel()
  }

  public func stop() {
    guard running else { return }
    running = false
    for monitor in monitors { NSEvent.removeMonitor(monitor) }
    monitors.removeAll()
    if let screenObserver { NotificationCenter.default.removeObserver(screenObserver) }
    screenObserver = nil
    if let resignKeyObserver { NotificationCenter.default.removeObserver(resignKeyObserver) }
    resignKeyObserver = nil
    model.update(screens: [], settings: settings)
    removePanels()
  }

  public func update(settings: NotchScreenSettings) {
    self.settings = settings
    if running { rebuild() }
  }

  /// The open shortcut (S8 registers Ctrl+Cmd+V and calls this).
  public func openFromShortcut() {
    model.openFromShortcut(pointerAt: NSEvent.mouseLocation)
  }

  // MARK: - Key focus (B1)

  /// Whether a shelf or preview panel is key: a Cmd+V posted now would
  /// reach Tote, not the app in front.
  public var holdsKeyFocus: Bool {
    panels.values.contains { $0.isKeyWindow } || previewPanels.values.contains { $0.isKeyWindow }
  }

  public func whenKeyFocusReleased(_ released: @escaping @MainActor () -> Void)
    -> any NotchCancellable
  {
    keyFocusWaiters.add(released)
  }

  private func checkKeyFocusReleased() {
    keyFocusWaiters.check(holdsKeyFocus: holdsKeyFocus)
  }

  /// Which panels may become key is `NotchModel.allowsKey(on:)` (B1).
  /// Static and separate so a test can check it on panels never shown.
  static func applyKeyAbility(
    of model: NotchModel, on screen: ScreenID, to panel: NotchPanel, preview: NotchPanel?
  ) {
    let allowed = model.allowsKey(on: screen)
    panel.allowsKey = allowed
    preview?.allowsKey = allowed
  }

  // MARK: - Screens

  private func rebuild() {
    model.update(screens: NSScreen.screens.map(ScreenInfo.init), settings: settings)
    removePanels()
    // A closed panel that was key is gone now.
    checkKeyFocusReleased()
    for placement in model.placements {
      let panel = NotchPanel(frame: placement.geometry.windowFrame)
      let host = NSHostingView(
        rootView: NotchHostView(
          model: model, screen: placement.screen.id, shelf: shelf, resources: resources))
      // The window frame comes from the geometry; the view must not resize it.
      host.sizingOptions = []
      panel.contentView = host
      panel.onEscape = { [weak self] in self?.model.escape(after: self?.shelf) }
      panel.onKey = { [weak self] press in self?.shelf?.handle(press) ?? false }
      panel.orderFrontRegardless()
      panels[placement.screen.id] = panel
      if let shelf, let resources, let frame = placement.geometry.previewFrame {
        previewPanels[placement.screen.id] = makePreviewPanel(
          frame: frame, screen: placement.screen.id, shelf: shelf, theme: resources.theme)
      }
    }
    apply()
  }

  private func makePreviewPanel(
    frame: CGRect, screen: ScreenID, shelf: ShelfModel, theme: ShelfTheme
  ) -> NotchPanel {
    let panel = NotchPanel(frame: frame)
    let host = NSHostingView(
      rootView: PreviewHostView(model: model, screen: screen, shelf: shelf, theme: theme))
    host.sizingOptions = []
    panel.contentView = host
    // Keys typed while the preview is key (after a click in it) still
    // drive the shelf, and Esc goes the same way as from the shelf panel.
    panel.onEscape = { [weak self] in self?.model.escape(after: self?.shelf) }
    panel.onKey = { [weak self] press in self?.shelf?.handle(press) ?? false }
    panel.orderFrontRegardless()
    return panel
  }

  private func removePanels() {
    for panel in panels.values { panel.close() }
    panels.removeAll()
    for panel in previewPanels.values { panel.close() }
    previewPanels.removeAll()
  }

  // MARK: - Input

  private static let buttonDowns: Set<NSEvent.EventType> = [
    .leftMouseDown, .rightMouseDown, .otherMouseDown,
  ]

  private func installMonitors() {
    let moves: NSEvent.EventTypeMask = [.mouseMoved, .leftMouseDragged, .rightMouseDragged]
    let downs: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown]
    // Global monitors see events sent to other apps (the pointer over the
    // menu bar or another app); local ones see events sent to our panels.
    // Mouse monitors need no permission; key monitors would.
    if let monitor = NSEvent.addGlobalMonitorForEvents(
      matching: moves.union(downs),
      handler: { [weak self] event in
        let isDown = Self.buttonDowns.contains(event.type)
        let location = NSEvent.mouseLocation
        MainActor.assumeIsolated { self?.pointer(at: location, down: isDown) }
      })
    {
      monitors.append(monitor)
    }
    if let monitor = NSEvent.addLocalMonitorForEvents(
      matching: moves.union(downs),
      handler: { [weak self] event in
        let isDown = Self.buttonDowns.contains(event.type)
        let location = NSEvent.mouseLocation
        MainActor.assumeIsolated { self?.pointer(at: location, down: isDown) }
        return event
      })
    {
      monitors.append(monitor)
    }
  }

  private func pointer(at location: CGPoint, down: Bool) {
    if down {
      model.pointerDown(at: location)
    } else {
      model.pointerMoved(to: location)
    }
  }

  // MARK: - State to panels

  private func observeModel() {
    withObservationTracking {
      apply()
    } onChange: { [weak self] in
      Task { @MainActor in
        guard let self, self.running else { return }
        self.observeModel()
      }
    }
  }

  /// Mouse and key focus follow the phase. Only the open shelf takes key,
  /// so the hover peek never steals typing from the app in front.
  private func apply() {
    let open = Set(panels.keys.filter { model.phase(on: $0) == .open })
    if !open.subtracting(openScreens).isEmpty {
      shelf?.opened()
    } else if open.isEmpty && !openScreens.isEmpty {
      // Drops the pages scrolled to; later copies only mark it stale.
      shelf?.closed()
    }
    openScreens = open
    // The shelf's expand button decides the size (S12); the notch follows.
    // Read here, so a change to `shelf.size` runs `apply` again.
    if let shelf, let screen = model.openScreen, model.size(on: screen) != shelf.size {
      model.resize(to: shelf.size)
    }
    for (screen, panel) in panels {
      panel.ignoresMouseEvents = !model.acceptsMouse(on: screen)
      let open = model.phase(on: screen) == .open
      let preview = previewPanels[screen]
      // The preview shows under the open shelf (not the expanded view)
      // when it has a card to show.
      let previewShown =
        model.canShowPreview(on: screen) && preview != nil && shelf?.preview.state != nil
      model.setPreviewShown(previewShown, on: screen)
      preview?.ignoresMouseEvents = !previewShown
      // Set before the order out below: AppKit may hand key focus from a
      // window ordered out to another of the app's windows that can take
      // it. Before B1 every Tote panel could (the always-ordered-in
      // preview, the other screens' panels, the one ordered back in), so
      // key focus could stay in Tote.
      Self.applyKeyAbility(of: model, on: screen, to: panel, preview: preview)
      // A click in the preview made it key (its menu and text selection
      // need that); the shelf panel does not take key back from it.
      if open, !panel.isKeyWindow, preview?.isKeyWindow != true {
        panel.makeKey()
      }
      for window in [panel, preview].compactMap({ $0 }) where !open && window.isKeyWindow {
        // There is no public "resign key". Ordering out and back hands key
        // focus back to the active app's window without activating Tote.
        window.orderOut(nil)
        window.orderFrontRegardless()
      }
    }
    // After the whole pass, so no waiting paste runs while a panel later in
    // the loop is still key.
    checkKeyFocusReleased()
  }
}

/// Reads one screen's state from the model, so SwiftUI redraws and
/// animates when the phase changes.
struct NotchHostView: View {
  let model: NotchModel
  let screen: ScreenID
  let shelf: ShelfModel?
  let resources: ShelfResources?

  var body: some View {
    if let placement = model.placements.first(where: { $0.screen.id == screen }) {
      let geometry = placement.geometry
      NotchView(
        geometry: geometry, phase: model.phase(on: screen), size: model.size(on: screen)
      ) {
        if let shelf, let resources {
          ShelfView(
            model: shelf,
            cameraWidth: geometry.style == .notch ? geometry.outline(for: .closed).body.width : 0,
            resources: resources)
        }
      }
      // The window holds the expanded size; a smaller canvas would be
      // centred in it. The notch hangs from the top.
      .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
  }
}

/// The preview panel for one screen: shows while that screen's shelf is
/// open and has a card previewed, and fades and slides in under it.
struct PreviewHostView: View {
  let model: NotchModel
  let screen: ScreenID
  let shelf: ShelfModel
  let theme: ShelfTheme

  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    let preview = model.canShowPreview(on: screen) ? shelf.preview.state : nil
    ZStack {
      if let preview {
        // The host's look and actions (S16), as on the shelf.
        ShelfPreviewView(
          preview: preview, theme: ShelfTheme(host: shelf.theme, cardSize: theme.cardSize),
          actions: shelf.actions(for: preview.id),
          onToggleCategory: { shelf.preview.toggleCategory($0) },
          onPick: { shelf.pick($0, on: preview.id) }
        )
        .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(y: -10)))
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .animation(
      reduceMotion ? NotchSpring.reducedMotion : NotchSpring.toward(.open).animation,
      value: preview != nil)
  }
}
