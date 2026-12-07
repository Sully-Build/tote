import CoreGraphics

/// A key the open menu acts on.
public enum ToteMenuKey: Sendable, Equatable {
  case up, down, left, right, enter, escape
  /// Type to jump: lights the next row whose title starts with it.
  case character(Character)

  /// The menu's view of a shelf key press. `nil` for a key the menu does
  /// not use (it still takes it while open; see `ShelfModel.handleBeforeText`).
  /// Space picks like Return, as in a macOS menu.
  public init?(_ press: ShelfKeyPress) {
    let mods = press.modifiers
    switch press.key {
    case .up where mods.isEmpty: self = .up
    case .down where mods.isEmpty: self = .down
    case .left where mods.isEmpty: self = .left
    case .right where mods.isEmpty: self = .right
    case .enter where mods.isEmpty, .space where mods.isEmpty: self = .enter
    case .escape: self = .escape
    case .character(let character) where mods.subtracting(.shift).isEmpty:
      self = .character(character)
    default: return nil
    }
  }
}

/// What a step asks the menu's owner to do.
public enum ToteMenuOutcome<Action: Sendable & Equatable>: Sendable, Equatable {
  case none
  /// Run this action and close the menu.
  case pick(Action)
  /// Close the menu (Esc at the top level, a press outside it).
  case close
}

/// The one hover timer. Starting it again restarts it.
public enum ToteMenuTimer: Sendable, Equatable {
  case start(Duration)
  case cancel
}

public struct ToteMenuStep<Action: Sendable & Equatable>: Sendable, Equatable {
  public var outcome: ToteMenuOutcome<Action> = .none
  public var timer: ToteMenuTimer?
  /// The hold timer of the press that opened the menu (item R7). Its own
  /// timer, so the hover timer (which restarts on every row) never resets
  /// it. When it runs out, call `openingPressHeld()`.
  public var pressTimer: ToteMenuTimer?

  public init(
    outcome: ToteMenuOutcome<Action> = .none, timer: ToteMenuTimer? = nil,
    pressTimer: ToteMenuTimer? = nil
  ) {
    self.outcome = outcome
    self.timer = timer
    self.pressTimer = pressTimer
  }
}

public enum ToteMenuTiming {
  /// The pointer rests this long on a submenu row before the submenu
  /// opens: long enough that passing over the row on the way to another
  /// does not flash it open, short enough to feel at once.
  public static let submenuDelay: Duration = .milliseconds(150)
  /// How long a pointer moving toward the open submenu may cross other
  /// rows before the row under it lights and the submenu closes.
  public static let diagonalGrace: Duration = .milliseconds(300)
  /// Item R7: the press that opened the menu, held this long, is a hold:
  /// its release picks the row under it. Shorter is a quick click, which
  /// only opens the menu. About the time a deliberate hold takes; a click
  /// is usually well under it.
  public static let holdToPick: Duration = .milliseconds(300)
}

/// The open menu: which row is lit in each open level, and how keys and the
/// pointer change that (item R4a). Pure, like `NotchInteraction`: it holds
/// no timer and touches no window. It returns a step, and its owner runs
/// the pick and the timer.
///
/// Levels: `highlights[0]` is the top level; each later entry is an open
/// submenu, opened from the lit row of the level before it. The keyboard
/// acts on the last (deepest) level.
///
/// Rules, with the reasons:
/// - Up and Down skip separators and disabled rows and stop at the ends
///   (no wrap): a held arrow stops on the last row instead of jumping back
///   to the top under the user's eyes.
/// - Right, Return or Space on a submenu row opens it with its first row
///   lit; Left or Esc closes it; Esc in the top level closes the menu.
/// - A letter lights the next row starting with it, from after the lit row
///   and wrapping; one letter, no typed word.
/// - Hover lights a row at once. A submenu opens after the pointer rests on
///   its row for `submenuDelay`, with nothing lit in it.
/// - Diagonal rule: while a submenu is open, a pointer move that ends
///   inside the triangle from the last pointer point to the submenu's near
///   corners is "on the way to the submenu": the submenu stays open, and
///   the row under the pointer lights only if the pointer is still on it
///   after `diagonalGrace`. Any other move lights the row under it at once.
/// - Hold, drag, release (R7): the press that opened the menu may stay
///   down and drag onto a row; its release picks that row. See
///   `beginOpeningPress(at:)` and `pointerUp(at:)`.
public struct ToteMenuState<Action: Sendable & Equatable>: Sendable, Equatable {
  public let menu: ToteMenu<Action>
  public private(set) var highlights: [Int?]
  /// Each open level's frame on the screen, root first, as laid out by
  /// `ToteMenuLayout` for the view. Empty until the view shows the menu.
  public private(set) var frames: [CGRect] = []
  private var lastPointer: CGPoint?
  private var hoverPending = false
  /// A button went down in the menu since it opened: the next release
  /// ends that press. See `pointerUp(at:)`.
  private var pressedInMenu = false
  /// The press that opened the menu, while its button is still down (R7).
  private var openingPress: OpeningPress?

  private struct OpeningPress: Sendable, Equatable {
    let origin: CGPoint
    /// The button stayed down for `holdToPick`.
    var held = false
    /// The pointer went more than `dragToPick` from `origin`.
    var moved = false

    mutating func track(_ point: CGPoint) {
      if hypot(point.x - origin.x, point.y - origin.y) > ToteMenuMetrics.dragToPick {
        moved = true
      }
    }
  }

  /// A menu opened from the keyboard lights its first row; one opened with
  /// the pointer lights nothing, as on macOS.
  public init(menu: ToteMenu<Action>, fromKeyboard: Bool = false) {
    self.menu = menu
    self.highlights = [fromKeyboard ? Self.first(in: menu.items) : nil]
  }

  init(menu: ToteMenu<Action>, highlights: [Int?]) {
    self.menu = menu
    self.highlights = highlights
  }

  /// The rows of each open level, for the view.
  public var levels: [ToteMenuLevel] {
    highlights.indices.map { level in
      let lit = highlights[level]
      let rows = items(at: level).enumerated().map { index, item in
        ToteMenuRow(
          id: index, title: item.title, kind: item.rowKind, isEnabled: item.isEnabled,
          isChecked: item.isChecked, isDestructive: item.role == .destructive,
          isLit: index == lit)
      }
      return ToteMenuLevel(rows: rows, openRow: level + 1 < highlights.count ? lit : nil)
    }
  }

  public mutating func setFrames(_ frames: [CGRect]) {
    self.frames = frames
  }

  // MARK: - Keys

  public mutating func handle(_ key: ToteMenuKey) -> ToteMenuStep<Action> {
    let timer = cancelHover()
    let level = highlights.count - 1
    let items = items(at: level)
    let lit = highlights[level]
    var outcome: ToteMenuOutcome<Action> = .none
    switch key {
    case .down:
      highlights[level] = lit.map { Self.next(in: items, after: $0) ?? $0 } ?? Self.first(in: items)
    case .up:
      highlights[level] =
        lit.map { Self.previous(in: items, before: $0) ?? $0 } ?? Self.last(in: items)
    case .right:
      openLitSubmenu(lightingFirst: true)
    case .enter:
      if let lit, items[lit].canBeLit {
        if case .action(let action) = items[lit].kind {
          outcome = .pick(action)
        } else {
          openLitSubmenu(lightingFirst: true)
        }
      }
    case .left:
      if level > 0 { highlights.removeLast() }
    case .escape:
      if level > 0 { highlights.removeLast() } else { outcome = .close }
    case .character(let character):
      if let match = Self.match(character, in: items, after: lit) { highlights[level] = match }
    }
    return ToteMenuStep(outcome: outcome, timer: timer)
  }

  // MARK: - Pointer

  public mutating func pointerMoved(to point: CGPoint) -> ToteMenuStep<Action> {
    openingPress?.track(point)
    let previous = lastPointer
    lastPointer = point
    guard let (level, row) = hit(point) else { return ToteMenuStep() }
    if let row, isSubmenuOpen(from: level), highlights[level] != row, let previous,
      level + 1 < frames.count,
      Self.isMoving(from: previous, to: point, toward: frames[level + 1])
    {
      hoverPending = true
      return ToteMenuStep(timer: .start(ToteMenuTiming.diagonalGrace))
    }
    return hover(level: level, row: row, opening: false)
  }

  /// The hover timer ran out: open the submenu the pointer rests on, or
  /// light the row a diagonal move ended on.
  public mutating func hoverDelayElapsed() -> ToteMenuStep<Action> {
    guard hoverPending else { return ToteMenuStep() }
    hoverPending = false
    guard let point = lastPointer, let (level, row) = hit(point) else { return ToteMenuStep() }
    return hover(level: level, row: row, opening: true)
  }

  /// The menu opened on a press that is still down (item R7): a right
  /// click, a Control-click or the three dots. Its release may pick (see
  /// `pointerUp(at:)`). Starts the hold timer.
  public mutating func beginOpeningPress(at point: CGPoint) -> ToteMenuStep<Action> {
    openingPress = OpeningPress(origin: point)
    return ToteMenuStep(pressTimer: .start(ToteMenuTiming.holdToPick))
  }

  /// The hold timer ran out with the opening press still down.
  public mutating func openingPressHeld() -> ToteMenuStep<Action> {
    openingPress?.held = true
    return ToteMenuStep()
  }

  /// A button went down. Outside every open level it closes the menu (and
  /// the click goes on to whatever is under it). It also ends an opening
  /// press whose release was lost: this is a new click.
  public mutating func pointerDown(at point: CGPoint) -> ToteMenuStep<Action> {
    let pressTimer: ToteMenuTimer? = openingPress == nil ? nil : .cancel
    openingPress = nil
    pressedInMenu = hit(point) != nil
    return pressedInMenu
      ? ToteMenuStep(pressTimer: pressTimer)
      : ToteMenuStep(outcome: .close, timer: cancelHover(), pressTimer: pressTimer)
  }

  /// A click ends on a row: picks an item, opens a submenu at once.
  ///
  /// Only a release whose press came while the menu was open picks (review
  /// round 1, must-fix). The click that opened the menu ends with its own
  /// release: a Control-click is a left click, and the menu opens with its
  /// corner at the pointer, so a pointer that slides a few points during
  /// the click would otherwise pick the first row (a host action) by
  /// mistake. That release, or any release with no press in the menu, does
  /// nothing. A press on one row and a release on another still picks that
  /// row, as in a macOS menu.
  ///
  /// Item R7 (user decision, FINAL) adds hold, drag, release: the release
  /// of the opening press picks the row under it, but only when that press
  /// was held `holdToPick` or moved more than `dragToPick`. A quick click,
  /// or one that wobbles a few points onto the first row, only opens the
  /// menu, so the slip above still never sends a host action. A release
  /// that is not over a row that can be picked never picks; one off the
  /// menu after a drag closes it (the user dragged away), as a macOS
  /// context menu does. A hold with no drag leaves the menu open.
  public mutating func pointerUp(at point: CGPoint) -> ToteMenuStep<Action> {
    if var press = openingPress {
      openingPress = nil
      press.track(point)
      guard press.held || press.moved else { return ToteMenuStep(pressTimer: .cancel) }
      guard let (level, row) = hit(point) else {
        return press.moved
          ? ToteMenuStep(outcome: .close, timer: cancelHover(), pressTimer: .cancel)
          : ToteMenuStep(pressTimer: .cancel)
      }
      guard let row else { return ToteMenuStep(pressTimer: .cancel) }
      var step = activate(level: level, row: row)
      step.pressTimer = .cancel
      return step
    }
    guard pressedInMenu else { return ToteMenuStep() }
    pressedInMenu = false
    guard let (level, row) = hit(point), let row else { return ToteMenuStep() }
    return activate(level: level, row: row)
  }

  /// A row pressed without the pointer (VoiceOver), or clicked.
  public mutating func activate(level: Int, row: Int) -> ToteMenuStep<Action> {
    guard level < highlights.count else { return ToteMenuStep() }
    let items = items(at: level)
    guard row < items.count, items[row].canBeLit else { return ToteMenuStep() }
    if case .action(let action) = items[row].kind {
      return ToteMenuStep(outcome: .pick(action), timer: cancelHover())
    }
    var step = hover(level: level, row: row, opening: true)
    step.timer = cancelHover() ?? step.timer
    return step
  }

  // MARK: - Helpers

  private func items(at level: Int) -> [ToteMenuItem<Action>] {
    var items = menu.items
    for parent in 0..<level {
      guard let lit = highlights[parent], let submenu = items[lit].submenu else { return [] }
      items = submenu.items
    }
    return items
  }

  private func isSubmenuOpen(from level: Int) -> Bool {
    level + 1 < highlights.count
  }

  /// The level and row under `point`, deepest level first (submenus lie
  /// on top). A point on a level's padding has no row.
  private func hit(_ point: CGPoint) -> (level: Int, row: Int?)? {
    for level in stride(from: min(frames.count, highlights.count) - 1, through: 0, by: -1)
    where frames[level].contains(point) {
      let rows = ToteMenuLayout.rowFrames(items(at: level).map(\.rowKind), in: frames[level])
      return (level, rows.firstIndex { $0.contains(point) })
    }
    return nil
  }

  /// Lights `row` in `level` and closes what is open past it. The open
  /// submenu of that same row stays. A submenu row starts the intent delay,
  /// or opens at once when `opening`.
  private mutating func hover(level: Int, row: Int?, opening: Bool) -> ToteMenuStep<Action> {
    let wasPending = hoverPending
    hoverPending = false
    let cancel: ToteMenuTimer? = wasPending ? .cancel : nil
    let items = items(at: level)
    guard let row, items[row].canBeLit else {
      // Padding, a separator or a disabled row: nothing lit in this level.
      // An open submenu stays while the pointer is on the padding next to
      // its row, but not on another row.
      if row != nil || !isSubmenuOpen(from: level) {
        highlights = Array(highlights.prefix(level + 1))
        highlights[level] = nil
      }
      return ToteMenuStep(timer: cancel)
    }
    if highlights[level] == row, isSubmenuOpen(from: level) {
      // Back on the row of the open submenu: keep it, close what is past it.
      highlights = Array(highlights.prefix(level + 2))
      return ToteMenuStep(timer: cancel)
    }
    highlights = Array(highlights.prefix(level + 1))
    highlights[level] = row
    guard items[row].submenu != nil else { return ToteMenuStep(timer: cancel) }
    if opening {
      openLitSubmenu(lightingFirst: false)
      return ToteMenuStep(timer: cancel)
    }
    hoverPending = true
    return ToteMenuStep(timer: .start(ToteMenuTiming.submenuDelay))
  }

  private mutating func openLitSubmenu(lightingFirst: Bool) {
    let level = highlights.count - 1
    guard let lit = highlights[level] else { return }
    let item = items(at: level)[lit]
    guard item.canBeLit, let submenu = item.submenu else { return }
    highlights.append(lightingFirst ? Self.first(in: submenu.items) : nil)
  }

  private mutating func cancelHover() -> ToteMenuTimer? {
    guard hoverPending else { return nil }
    hoverPending = false
    return .cancel
  }

  /// Inside the triangle from `start` to the submenu's two corners on the
  /// side facing the pointer.
  static func isMoving(from start: CGPoint, to point: CGPoint, toward submenu: CGRect) -> Bool {
    let edgeX = submenu.midX >= start.x ? submenu.minX : submenu.maxX
    let top = CGPoint(x: edgeX, y: submenu.maxY)
    let bottom = CGPoint(x: edgeX, y: submenu.minY)
    func side(_ a: CGPoint, _ b: CGPoint, _ c: CGPoint) -> CGFloat {
      (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x)
    }
    let d1 = side(start, top, point)
    let d2 = side(top, bottom, point)
    let d3 = side(bottom, start, point)
    let hasNegative = d1 < 0 || d2 < 0 || d3 < 0
    let hasPositive = d1 > 0 || d2 > 0 || d3 > 0
    return !(hasNegative && hasPositive) && point != start
  }

  static func first(in items: [ToteMenuItem<Action>]) -> Int? {
    items.firstIndex(where: \.canBeLit)
  }

  static func last(in items: [ToteMenuItem<Action>]) -> Int? {
    items.lastIndex(where: \.canBeLit)
  }

  static func next(in items: [ToteMenuItem<Action>], after index: Int) -> Int? {
    items.indices.dropFirst(index + 1).first { items[$0].canBeLit }
  }

  static func previous(in items: [ToteMenuItem<Action>], before index: Int) -> Int? {
    items.indices.prefix(index).last { items[$0].canBeLit }
  }

  static func match(_ character: Character, in items: [ToteMenuItem<Action>], after index: Int?)
    -> Int?
  {
    let letter = String(character).lowercased()
    let start = (index ?? -1) + 1
    let order = Array(items.indices.dropFirst(start)) + Array(items.indices.prefix(start))
    return order.first { items[$0].canBeLit && items[$0].title.lowercased().hasPrefix(letter) }
  }
}
