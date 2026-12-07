import CoreGraphics

/// Something that can open or close the notch. Pointer positions are in
/// screen coordinates and come from mouse monitors that see the whole
/// screen, so one stream of events serves every notch window.
public enum NotchEvent: Equatable, Sendable {
  case pointerMoved(CGPoint)
  case pointerDown(CGPoint)
  case hoverDelayElapsed
  case leaveDelayElapsed
  /// The open shortcut (Ctrl+Cmd+V; S8 registers it).
  case openRequested
  case escape
  /// Tote pasted a clip into the app in front (S8).
  case pasted
  /// Another screen's notch opened, or the host asked to close.
  case closeRequested
  /// The preview panel (S11) showed or hid under the open shelf.
  case previewChanged(shown: Bool)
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
  /// Whether the last known pointer position is on the shape.
  public private(set) var pointerInside = false
  /// The preview panel is showing. While the shelf is open, its frame
  /// counts as inside, so moving down into it or clicking it does not
  /// close the shelf.
  public private(set) var previewShown = false
  private var lastPointer: CGPoint?
  private var runningTimers: Set<NotchTimer> = []

  public init(geometry: NotchGeometry) {
    self.geometry = geometry
  }

  /// Whether the panel should take mouse events. While closed it must not,
  /// or its transparent window would block the menu bar under it. It must
  /// once the pointer is on the notch, so the click that opens it lands.
  public var acceptsMouse: Bool {
    phase != .closed || pointerInside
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
    }
  }

  private mutating func move(to newPhase: NotchPhase) -> [NotchEffect] {
    phase = newPhase
    pointerInside = lastPointer.map(contains) ?? false
    let effects = [NotchTimer.hover, .leave].filter(runningTimers.contains).map(NotchEffect.cancel)
    runningTimers.removeAll()
    return effects
  }

  /// On the shape in the current phase, or on the shown preview while open.
  private func contains(_ point: CGPoint) -> Bool {
    if geometry.contains(point, in: phase) { return true }
    guard phase == .open, previewShown, let preview = geometry.previewFrame else { return false }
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
