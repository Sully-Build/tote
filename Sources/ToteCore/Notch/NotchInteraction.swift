import CoreGraphics

/// Something that can open or close the notch. Pointer positions are in
/// screen coordinates and come from mouse monitors that see the whole
/// screen, so one stream of events serves every notch window.
public enum NotchEvent: Equatable, Sendable {
  case pointerMoved(CGPoint)
  case pointerDown(CGPoint)
  case hoverDelayElapsed
  case leaveDelayElapsed
  /// The open shortcut (Cmd+Shift+V by default; S8 registers it). Opens
  /// only: on an open shelf it does nothing (decisions.md Q3).
  case openRequested
  case escape
  /// Tote pasted a clip into the app in front (S8).
  case pasted
  /// Another screen's notch opened, or the host asked to close.
  case closeRequested
  /// The shelf's top-right button (S12): switch the open notch to this
  /// size. Ignored unless open.
  case resizeRequested(NotchSize)
  /// The preview panel (S11) showed or hid under the open shelf.
  case previewChanged(shown: Bool)
  /// The card menu's panels (item R4a) moved, opened or closed: one frame
  /// per open level, empty when no menu shows.
  case menuChanged(frames: [CGRect])
}

/// The two delays in DESIGN.md section 3.
public enum NotchTimer: Hashable, Sendable {
  /// Pointer resting on the closed notch before it peeks.
  case hover
  /// Pointer away from the peek or the open shelf before it closes.
  case leave
}

/// What the state machine asks its owner to do. Starting a timer that is
/// already running restarts it.
public enum NotchEffect: Equatable, Sendable {
  case start(NotchTimer, after: Duration)
  case cancel(NotchTimer)
}

public enum NotchTiming {
  /// DESIGN.md section 3: "Hover for 0.3 s makes the notch grow a little."
  public static let hoverDelay: Duration = .milliseconds(300)
  /// DESIGN.md section 3: "Mouse leaves (after a short delay)". Long enough
  /// that a pointer overshooting the edge by a few points does not close
  /// the shelf; short enough that it feels like it follows the mouse.
  public static let leaveDelay: Duration = .milliseconds(400)
}

/// When one notch window opens and closes. Pure: it holds no timers and
/// touches no window; it returns effects, and `NotchModel` runs them.
///
/// "Inside" always means the body of the shape in the current phase, so the
/// grown peek and the open shelf keep the pointer inside as they grow.
/// Timers start only when the pointer crosses the edge. A phase change
/// re-reads where the pointer is without starting one, so the notch does not
/// peek again right after Esc while the pointer still rests on it.
public struct NotchInteraction: Equatable, Sendable {
  public let geometry: NotchGeometry
  public private(set) var phase: NotchPhase = .closed
  /// The open notch's size. Every close goes back to the shelf, so the
  /// notch always opens as the shelf (DESIGN.md decision 19: the shelf is
  /// the notch; expanded is one click away).
  public private(set) var size: NotchSize = .shelf
  /// Whether the last known pointer position is inside: on the shape, or
  /// on the shown preview while the shelf is open.
  public private(set) var pointerInside = false
  /// The preview panel is showing. While the shelf is open, its frame
  /// counts as inside, so moving down into it or clicking it does not
  /// close the shelf.
  public private(set) var previewShown = false
  /// The card menu's panels while it shows (item R4a). While the shelf is
  /// open they count as inside, like the preview: the menu may hang past
  /// the shelf, and moving onto it or clicking a row must not close it.
  public private(set) var menuFrames: [CGRect] = []
  private var lastPointer: CGPoint?
  private var runningTimers: Set<NotchTimer> = []

  public init(geometry: NotchGeometry) {
    self.geometry = geometry
  }

  /// Whether the panel should take mouse events: only while the pointer
  /// is on the shape. The window is clear wherever the shape is not (around
  /// the closed notch, and under the open shelf, since S12 sizes the window
  /// for the expanded view); taking the mouse there would block the menu bar
  /// and the app below. On the closed notch it must, so the opening click
  /// lands. When the pointer position is not known yet (opened by the
  /// shortcut before any move), the open shape takes it.
  ///
  /// On the shape itself, not on the preview: the preview is its own panel
  /// (S11), and the clear lower part of this window lies under it, so this
  /// panel must not take the clicks meant for the preview.
  public var acceptsMouse: Bool {
    if let lastPointer { return geometry.contains(lastPointer, in: phase, size: size) }
    return phase != .closed
  }

  /// Whether the preview panel may show (S11 + S12): only under the open
  /// shelf. The expanded view is taller and covers the preview's place.
  public var canShowPreview: Bool {
    phase == .open && size == .shelf && geometry.previewFrame != nil
  }

  public mutating func handle(_ event: NotchEvent) -> [NotchEffect] {
    switch event {
    case .pointerMoved(let point):
      lastPointer = point
      return pointerMayHaveCrossed(inside: contains(point))

    case .previewChanged(let shown):
      previewShown = shown
      guard let lastPointer else { return [] }
      return pointerMayHaveCrossed(inside: contains(lastPointer))

    case .menuChanged(let frames):
      menuFrames = phase == .open ? frames : []
      guard let lastPointer else { return [] }
      return pointerMayHaveCrossed(inside: contains(lastPointer))

    case .pointerDown(let point):
      lastPointer = point
      if contains(point) {
        return phase == .open ? [] : move(to: .open)
      }
      return phase == .closed ? [] : move(to: .closed)

    case .hoverDelayElapsed:
      runningTimers.remove(.hover)
      guard phase == .closed, pointerInside else { return [] }
      return move(to: .peek)

    case .leaveDelayElapsed:
      runningTimers.remove(.leave)
      guard phase != .closed, !pointerInside else { return [] }
      return move(to: .closed)

    case .openRequested:
      return phase == .open ? [] : move(to: .open)

    case .escape, .pasted, .closeRequested:
      return phase == .closed ? [] : move(to: .closed)

    case .resizeRequested(let newSize):
      guard phase == .open, newSize != size else { return [] }
      size = newSize
      pointerInside = lastPointer.map(contains) ?? false
      return []
    }
  }

  private mutating func move(to newPhase: NotchPhase) -> [NotchEffect] {
    phase = newPhase
    if newPhase != .open {
      size = .shelf
      menuFrames = []
    }
    pointerInside = lastPointer.map(contains) ?? false
    let effects = [NotchTimer.hover, .leave].filter(runningTimers.contains).map(NotchEffect.cancel)
    runningTimers.removeAll()
    return effects
  }

  /// On the shape in the current phase and size, or on the shown preview
  /// while the shelf (not the expanded view) is open.
  private func contains(_ point: CGPoint) -> Bool {
    if geometry.contains(point, in: phase, size: size) { return true }
    if phase == .open, menuFrames.contains(where: { $0.contains(point) }) { return true }
    guard canShowPreview, previewShown, let preview = geometry.previewFrame else { return false }
    return preview.contains(point)
  }

  private mutating func pointerMayHaveCrossed(inside: Bool) -> [NotchEffect] {
    guard inside != pointerInside else { return [] }
    pointerInside = inside
    switch (phase, inside) {
    case (.closed, true): return start(.hover, after: NotchTiming.hoverDelay)
    case (.closed, false): return cancel(.hover)
    case (_, false): return start(.leave, after: NotchTiming.leaveDelay)
    case (_, true): return cancel(.leave)
    }
  }

  private mutating func start(_ timer: NotchTimer, after delay: Duration) -> [NotchEffect] {
    runningTimers.insert(timer)
    return [.start(timer, after: delay)]
  }

  private mutating func cancel(_ timer: NotchTimer) -> [NotchEffect] {
    guard runningTimers.remove(timer) != nil else { return [] }
    return [.cancel(timer)]
  }
}
