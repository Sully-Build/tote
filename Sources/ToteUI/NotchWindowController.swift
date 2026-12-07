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
  /// Screens whose shelf was open at the last check, to tell the shelf
  /// when it opens.
  private var openScreens: Set<ScreenID> = []
  private var monitors: [Any] = []
  private var screenObserver: NSObjectProtocol?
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
    observeModel()
  }

  public func stop() {
    guard running else { return }
    running = false
    for monitor in monitors { NSEvent.removeMonitor(monitor) }
    monitors.removeAll()
    if let screenObserver { NotificationCenter.default.removeObserver(screenObserver) }
    screenObserver = nil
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

  // MARK: - Screens

  private func rebuild() {
    model.update(screens: NSScreen.screens.map(ScreenInfo.init), settings: settings)
    removePanels()
    for placement in model.placements {
      let panel = NotchPanel(frame: placement.geometry.windowFrame)
      let host = NSHostingView(
        rootView: NotchHostView(
          model: model, screen: placement.screen.id, shelf: shelf, resources: resources))
      // The window frame comes from the geometry; the view must not resize it.
      host.sizingOptions = []
      panel.contentView = host
      // Esc steps out of the category editor first (S12); otherwise it
      // closes the notch.
      panel.onEscape = { [weak self] in
        guard let self else { return }
        if self.shelf?.escape() != true { self.model.escape() }
      }
      panel.onKey = { [weak self] press in self?.shelf?.handle(press) ?? false }
      panel.orderFrontRegardless()
      panels[placement.screen.id] = panel
    }
    apply()
  }

  private func removePanels() {
    for panel in panels.values { panel.close() }
    panels.removeAll()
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
      if open, !panel.isKeyWindow {
        panel.makeKey()
      } else if !open, panel.isKeyWindow {
        // There is no public "resign key". Ordering out and back hands key
        // focus back to the active app's window without activating Tote.
        panel.orderOut(nil)
        panel.orderFrontRegardless()
      }
    }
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
