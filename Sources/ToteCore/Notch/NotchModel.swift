import CoreGraphics
import Observation

/// The notch state for every screen: the one observable model ToteUI reads
/// (DESIGN.md section 4, "State"). ToteUI feeds it raw input (pointer
/// positions, clicks, Esc) and draws what it says; every decision about
/// opening and closing is made here.
@MainActor @Observable public final class NotchModel {
  public private(set) var placements: [NotchPlacement] = []
  private var interactions: [ScreenID: NotchInteraction] = [:]

  @ObservationIgnored private let scheduler: any NotchScheduler
  @ObservationIgnored private var timers: [TimerKey: any NotchCancellable] = [:]

  private struct TimerKey: Hashable {
    let screen: ScreenID
    let timer: NotchTimer
  }

  public init(scheduler: any NotchScheduler) {
    self.scheduler = scheduler
  }

  /// Rebuilds every placement after a screen change or a settings change.
  /// Everything closes: a shelf laid out for the old frame would be in the
  /// wrong place, and a pending timer would act on a screen that is gone.
  public func update(screens: [ScreenInfo], settings: NotchScreenSettings) {
    for timer in timers.values { timer.cancel() }
    timers.removeAll()
    placements = NotchPlacement.all(for: screens, settings: settings)
    interactions = Dictionary(
      uniqueKeysWithValues: placements.map {
        ($0.screen.id, NotchInteraction(geometry: $0.geometry))
      })
  }

  public func phase(on screen: ScreenID) -> NotchPhase {
    interactions[screen]?.phase ?? .closed
  }

  /// The size of the notch on `screen`; the shelf unless it is open and
  /// expanded.
  public func size(on screen: ScreenID) -> NotchSize {
    interactions[screen]?.size ?? .shelf
  }

  /// Switches the open notch between the shelf and the expanded view (the
  /// shelf's top-right button, S12). Does nothing when no notch is open.
  public func resize(to size: NotchSize) {
    guard let openScreen else { return }
    send(.resizeRequested(size), to: openScreen)
  }

  /// Whether the shelf and preview panels on `screen` may become key: only
  /// while that screen's shelf is open (B1). A closed panel that could take
  /// key would get it back from AppKit when another Tote panel orders out,
  /// and a paste's Cmd+V would then beep in Tote, not paste.
  public func allowsKey(on screen: ScreenID) -> Bool {
    phase(on: screen) == .open
  }

  /// Whether the panel on `screen` should take mouse events.
  public func acceptsMouse(on screen: ScreenID) -> Bool {
    interactions[screen]?.acceptsMouse ?? false
  }

  /// Whether the preview panel under `screen`'s shelf is showing.
  public func isPreviewShown(on screen: ScreenID) -> Bool {
    interactions[screen]?.previewShown ?? false
  }

  /// Whether the preview panel may show on `screen`: the shelf is open
  /// there and not expanded (S12 covers the preview's place), and the
  /// screen has room for one.
  public func canShowPreview(on screen: ScreenID) -> Bool {
    interactions[screen]?.canShowPreview ?? false
  }

  /// The preview panel showed or hid on `screen` (S11). While it shows, it
  /// is part of the open notch for leaving and clicking outside.
  public func setPreviewShown(_ shown: Bool, on screen: ScreenID) {
    guard interactions[screen]?.previewShown != shown else { return }
    send(.previewChanged(shown: shown), to: screen)
  }

  /// The card menu's panels showed, moved or closed (item R4a). They
  /// belong to the open screen; every other screen forgets any it had.
  public func setMenuFrames(_ frames: [CGRect]) {
    for placement in placements {
      let screen = placement.screen.id
      let wanted = screen == openScreen ? frames : []
      guard interactions[screen]?.menuFrames != wanted else { continue }
      send(.menuChanged(frames: wanted), to: screen)
    }
  }

  /// The screen whose shelf is open, if any. At most one is.
  public var openScreen: ScreenID? {
    placements.first { interactions[$0.screen.id]?.phase == .open }?.screen.id
  }

  public func pointerMoved(to point: CGPoint) {
    sendToAll(.pointerMoved(point))
  }

  /// A mouse button went down anywhere. A click on one notch is a click
  /// outside every other notch, so the other shelves close.
  public func pointerDown(at point: CGPoint) {
    sendToAll(.pointerDown(point))
  }

  /// The open shortcut. Opens on the screen under the pointer, since that
  /// is where the user is looking; when that screen is off, on the first
  /// placed screen (the one with the menu bar comes first from `NSScreen`).
  public func openFromShortcut(pointerAt point: CGPoint) {
    let underPointer = placements.first { contains($0.screen.frame, point) }
    guard let target = underPointer ?? placements.first else { return }
    for placement in placements where placement.screen.id != target.screen.id {
      send(.closeRequested, to: placement.screen.id)
    }
    send(.openRequested, to: target.screen.id)
  }

  /// Esc from either panel (shelf or preview), in one order: the shelf's
  /// category editor first (S12); when nothing there takes it, the notch
  /// closes, and the preview with it (S11).
  public func escape(after shelf: ShelfModel?) {
    if shelf?.escape() == true { return }
    escape()
  }

  public func escape() {
    sendToAll(.escape)
  }

  /// Tote pasted into the app in front (S8 calls this).
  public func didPaste() {
    sendToAll(.pasted)
  }

  private func sendToAll(_ event: NotchEvent) {
    for placement in placements {
      send(event, to: placement.screen.id)
    }
  }

  private func send(_ event: NotchEvent, to screen: ScreenID) {
    guard var interaction = interactions[screen] else { return }
    let effects = interaction.handle(event)
    // Only write back on change, so observers do not redraw on every move.
    if interaction != interactions[screen] {
      interactions[screen] = interaction
    }
    for effect in effects {
      run(effect, on: screen)
    }
  }

  private func run(_ effect: NotchEffect, on screen: ScreenID) {
    switch effect {
    case .start(let timer, let delay):
      let key = TimerKey(screen: screen, timer: timer)
      timers[key]?.cancel()
      timers[key] = scheduler.schedule(after: delay) { [weak self] in
        self?.timers[key] = nil
        self?.send(timer == .hover ? .hoverDelayElapsed : .leaveDelayElapsed, to: screen)
      }
    case .cancel(let timer):
      timers.removeValue(forKey: TimerKey(screen: screen, timer: timer))?.cancel()
    }
  }

  /// Top edge inclusive, like `NotchGeometry.contains`: a pointer pushed
  /// to the top of a screen reports its `maxY`.
  private func contains(_ frame: CGRect, _ point: CGPoint) -> Bool {
    point.x >= frame.minX && point.x < frame.maxX && point.y >= frame.minY && point.y <= frame.maxY
  }
}
