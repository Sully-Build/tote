import CoreGraphics
import Observation

/// What takes a drop: the capture pipeline (R2a's seam). Behind a protocol
/// so `NotchDrops` is tested without the real pipeline too.
@MainActor public protocol DropTaker: AnyObject {
  /// Reads `drop` now and stores it on the worker; `done` runs exactly once
  /// on the main actor. Returns whether the drop was read and handed to the
  /// store (`CapturePipeline.takeDrop`).
  func take(
    _ drop: any DropSource, sourceApp: SourceApp?,
    then done: @escaping @MainActor (DropOutcome) -> Void
  ) -> Bool

  /// `.notReady` or `.skipped(_)` when a drag with these types from
  /// `sourceApp` would be refused now; `nil` when it may be dropped. Reads
  /// nothing from the drag (`CapturePipeline.dropRefusal`). The checks that
  /// need content (patterns, size) run only on the drop.
  func refusal(types: [[PasteboardType]], sourceApp: SourceApp?) -> DropOutcome?
}

extension CapturePipeline: DropTaker {
  public func take(
    _ drop: any DropSource, sourceApp: SourceApp?,
    then done: @escaping @MainActor (DropOutcome) -> Void
  ) -> Bool {
    takeDrop(drop, sourceApp: sourceApp, then: done)
  }

  public func refusal(types: [[PasteboardType]], sourceApp: SourceApp?) -> DropOutcome? {
    dropRefusal(types: types, sourceApp: sourceApp)
  }
}

/// Why Tote will not keep a drag, said in a few plain words (round 1 fix
/// 1, user decision FINAL). No content and no app name in it.
public enum DropRefusalHint: Equatable, Sendable, CaseIterable {
  case paused
  case ignoredApp
  /// Marked private or secret: rule 6 types, the built-in list (password
  /// managers), or a pattern check.
  case privateContent
  /// A type on the user's skip list.
  case skippedType
  /// Nothing Tote keeps: a file promise only (Photos), or no file, image or
  /// text.
  case unsupported
  case tooLarge
  /// The host's settings have not arrived yet.
  case notReady
  /// Tote wrote it.
  case fromTote

  /// The reason for a refused outcome; `nil` for one that is not refused.
  public init?(_ outcome: DropOutcome) {
    switch outcome {
    case .stored, .failed: return nil
    case .notReady: self = .notReady
    case .skipped(.nothingToStore), .skipped(.unreadable): self = .unsupported
    case .skipped(.ownWrite): self = .fromTote
    case .skipped(.rule(let rule)):
      switch rule {
      case .paused: self = .paused
      case .ignoredApp: self = .ignoredApp
      case .sensitiveType, .sensitiveContent: self = .privateContent
      case .skippedType: self = .skippedType
      case .tooLarge: self = .tooLarge
      }
    }
  }

  /// The second line of the early refused look.
  public var text: String {
    switch self {
    case .paused: "Tote is paused"
    case .ignoredApp: "Tote ignores this app"
    case .privateContent: "The app marked this private"
    case .skippedType: "Tote skips this type"
    case .unsupported: "Tote can't save this kind yet"
    case .tooLarge: "Too large to save"
    case .notReady: "Tote is still starting"
    case .fromTote: "This came from Tote"
    }
  }
}

/// What the open notch shows for a drag or a drop, over the shelf.
public enum NotchDropLook: Equatable, Sendable {
  /// A drag Tote can take is over the open notch: "drop here".
  case target
  /// The last drop was not stored (pause, a rule, a file promise, nothing
  /// Tote keeps). Shows for `NotchDrops.refusedDuration`, then the shelf.
  case refused
  /// A drag is over the open notch that Tote already knows it will refuse,
  /// from its type list and the app in front alone (round 1 fix 1). Shows
  /// while the drag stays; AppKit is told there is no drop.
  case willRefuse(DropRefusalHint)

  /// The main line of the look. Short and plain, in Tote's own words.
  public var text: String {
    switch self {
    case .target: "Drop to save"
    case .refused, .willRefuse: "Not saved"
    }
  }

  /// A second, smaller line: why, when Tote knows before the drop.
  public var detail: String? {
    if case .willRefuse(let hint) = self { return hint.text }
    return nil
  }
}

/// Drags into the notch (item R2b): when a drag opens the notch as a drop
/// target, what the open notch shows, and what a drop does. Every decision
/// is here; ToteUI only passes mouse events and AppKit's drop calls in.
///
/// A drag is noticed with no permission: the mouse-down, mouse-dragged and
/// mouse-up events of global and local monitors, and the drag pasteboard's
/// change count and type list. Its data is read only on the drop.
@MainActor @Observable public final class NotchDrops {
  /// How long the refused look shows before the shelf comes back.
  public static let refusedDuration: Duration = .milliseconds(1500)

  /// Every drop outcome, for tests and logs. Holds no content (rule 7).
  @ObservationIgnored public var onOutcome: (@MainActor (DropOutcome) -> Void)?

  /// The screen whose notch a drag Tote can take is aiming at.
  private var target: ScreenID?
  /// The screen showing the refused look.
  private var refused: ScreenID?
  /// Why the drag over `target` will be refused, when that is known before
  /// the drop; `nil`: it may be dropped.
  private var early: DropRefusalHint?

  @ObservationIgnored private let notch: NotchModel
  @ObservationIgnored private let taker: any DropTaker
  @ObservationIgnored private let shelf: ShelfModel?
  @ObservationIgnored private let frontmost: (any FrontmostAppSource)?
  @ObservationIgnored private let dragPasteboard: any PasteboardSource
  @ObservationIgnored private let scheduler: any NotchScheduler
  /// The drag pasteboard's change count at the last mouse-down. A drag
  /// writes the drag pasteboard, so a new count after it means a drag is
  /// in flight; the same count means a plain mouse drag (a window moved,
  /// text selected). `nil`: no mouse is down.
  @ObservationIgnored private var countAtMouseDown: Int?
  /// The last mouse-down was in a Tote window: a drag that follows is a
  /// card dragged out of the shelf (S13).
  @ObservationIgnored private var mouseDownInTote = false
  /// The drag in flight, read once per drag pasteboard change.
  @ObservationIgnored private var drag: (changeCount: Int, snapshot: DragSnapshot)?
  @ObservationIgnored private var refusedTimer: (any NotchCancellable)?

  /// - Parameters:
  ///   - dragPasteboard: `NSPasteboard(name: .drag)` in production. Only its
  ///     change count and type list are read.
  ///   - frontmost: the app in front at the drop, named as the clip's
  ///     source. The notch never takes focus, so that is the app the drag
  ///     came from in the usual case; a drag's `org.nspasteboard.source`
  ///     marker wins anyway.
  public init(
    notch: NotchModel, taker: any DropTaker, shelf: ShelfModel?,
    frontmost: (any FrontmostAppSource)?, dragPasteboard: any PasteboardSource,
    scheduler: any NotchScheduler
  ) {
    self.notch = notch
    self.taker = taker
    self.shelf = shelf
    self.frontmost = frontmost
    self.dragPasteboard = dragPasteboard
    self.scheduler = scheduler
  }

  /// What the open notch on `screen` shows over the shelf, if anything.
  public func look(on screen: ScreenID) -> NotchDropLook? {
    guard notch.phase(on: screen) == .open else { return nil }
    if refused == screen { return .refused }
    if target == screen { return early.map(NotchDropLook.willRefuse) ?? .target }
    return nil
  }

  // MARK: - Mouse events (every screen, from the monitors)

  /// The left button went down. `inTote`: in one of Tote's own windows.
  public func mouseDown(inTote: Bool) {
    countAtMouseDown = dragPasteboard.changeCount
    mouseDownInTote = inTote
    drag = nil
    if target != nil { target = nil }
    if early != nil { early = nil }
  }

  /// The mouse moved with the left button down. Call after
  /// `NotchModel.pointerMoved(to:)`, so the notch knows where the pointer
  /// is when it opens.
  ///
  /// The place first: the drag pasteboard is asked only near a notch, not
  /// on every mouse event of every window move or text selection.
  public func mouseDragged(to point: CGPoint) {
    guard let screen = notch.dragTarget(at: point), let snapshot = currentDrag(),
      DragIn.opensTarget(snapshot)
    else { return }
    aim(at: screen, types: snapshot.itemTypes)
  }

  /// The left button went up, or the mouse moved with no button down: any
  /// drag is over. The notch then closes in the usual ways.
  public func mouseUp() {
    countAtMouseDown = nil
    mouseDownInTote = false
    drag = nil
    if target != nil { target = nil }
    if early != nil { early = nil }
  }

  // MARK: - The drop target (AppKit's drag destination on `screen`)

  /// A drag entered or moved over the notch panel on `screen`. Returns
  /// whether the panel takes it. `fromTote`: AppKit says the drag's source
  /// is in this app (a shelf card, S13). A drag Tote already knows it will
  /// refuse opens the notch to say why, but is not taken.
  public func dragOver(types: [[PasteboardType]], fromTote: Bool, on screen: ScreenID) -> Bool {
    guard DragIn.opensTarget(DragSnapshot(itemTypes: types, fromTote: fromTote)) else {
      return false
    }
    aim(at: screen, types: types)
    return early == nil
  }

  /// AppKit's `performDragOperation` on `screen`: the drag still holds its
  /// data. Returns whether the drop was taken. A refused drop shows the
  /// refused look; a stored one leaves the shelf open on `screen` with the
  /// new card first and selected (R2 decision 3). Never the clipboard (R2
  /// decision 4), and never key focus (AGENTS.md rule 5).
  @discardableResult
  public func drop(_ source: any DropSource, on screen: ScreenID, fromTote: Bool) -> Bool {
    mouseUp()
    // S13: a card dropped back on the shelf does nothing at all.
    guard !fromTote else { return false }
    // The shelf stays open after the drop, also when the drop landed before
    // the monitor opened it. Without key focus.
    notch.openForDrag(on: screen)
    return taker.take(source, sourceApp: frontmost?.frontmostApp) { [weak self] outcome in
      self?.finish(outcome, on: screen)
    }
  }

  // MARK: - Private

  private func finish(_ outcome: DropOutcome, on screen: ScreenID) {
    onOutcome?(outcome)
    if case .stored(let id) = outcome {
      endRefused()
      shelf?.reveal(id)
    } else {
      showRefused(on: screen)
    }
  }

  private func aim(at screen: ScreenID, types: [[PasteboardType]]) {
    endRefused()
    // Only on change: this runs on every mouse move, and each write would
    // redraw every observer.
    if target != screen { target = screen }
    let hint = earlyRefusal(types: types)
    if early != hint { early = hint }
    notch.openForDrag(on: screen)
  }

  /// R2a's checks that need no content, with the app in front as the
  /// source. A drag that names its own source (`org.nspasteboard.source`)
  /// is checked with no app: the marker is data, read only on the drop,
  /// and it wins over the app in front there.
  private func earlyRefusal(types: [[PasteboardType]]) -> DropRefusalHint? {
    let namesItsSource = types.joined().contains(.source)
    let app = namesItsSource ? nil : frontmost?.frontmostApp
    return taker.refusal(types: types, sourceApp: app).flatMap(DropRefusalHint.init)
  }

  private func showRefused(on screen: ScreenID) {
    refusedTimer?.cancel()
    refused = screen
    refusedTimer = scheduler.schedule(after: Self.refusedDuration) { [weak self] in
      self?.refusedTimer = nil
      self?.refused = nil
    }
  }

  private func endRefused() {
    refusedTimer?.cancel()
    refusedTimer = nil
    if refused != nil { refused = nil }
  }

  /// The drag in flight, or `nil` when the mouse is only dragged (no new
  /// drag pasteboard content since the mouse went down).
  private func currentDrag() -> DragSnapshot? {
    guard let countAtMouseDown else { return nil }
    let count = dragPasteboard.changeCount
    guard count != countAtMouseDown else { return nil }
    if let drag, drag.changeCount == count { return drag.snapshot }
    let snapshot = DragSnapshot(
      itemTypes: dragPasteboard.itemTypes() ?? [], fromTote: mouseDownInTote)
    drag = (count, snapshot)
    return snapshot
  }
}
