import CoreGraphics

/// Tote's own menu (item R4a): a tree of rows that the black menu view in
/// ToteUI draws in place of an AppKit `NSMenu`. A plain value, so what a
/// menu holds, which rows can be lit and what a pick sends are decided and
/// tested here, and the view only draws it.
///
/// `Action` is what a pick sends back to the menu's owner (the card menu
/// uses `ShelfCardMenu.Command`), so a pick runs the owner's own code and
/// never a second copy of it.
public struct ToteMenu<Action: Sendable & Equatable>: Sendable, Equatable {
  public var items: [ToteMenuItem<Action>]

  public init(_ items: [ToteMenuItem<Action>]) {
    self.items = items
  }
}

/// How a row draws: the destructive role is for Delete (R6), so a slip
/// onto it is easy to see.
public enum ToteMenuRole: Sendable, Equatable {
  case normal, destructive
}

/// What a row is, for layout and drawing.
public enum ToteMenuRowKind: Sendable, Equatable {
  case item, submenu, separator
}

public struct ToteMenuItem<Action: Sendable & Equatable>: Sendable, Equatable {
  public enum Kind: Sendable, Equatable {
    case action(Action)
    /// Opens to the side (user decision 1: like macOS, on hover or Right).
    case submenu(ToteMenu<Action>)
    case separator
  }

  public var title: String
  public var kind: Kind
  public var isEnabled: Bool
  public var isChecked: Bool
  public var role: ToteMenuRole

  public init(
    title: String, kind: Kind, isEnabled: Bool = true, isChecked: Bool = false,
    role: ToteMenuRole = .normal
  ) {
    self.title = title
    self.kind = kind
    self.isEnabled = isEnabled
    self.isChecked = isChecked
    self.role = role
  }

  public static func action(
    _ title: String, _ action: Action, isEnabled: Bool = true, isChecked: Bool = false,
    role: ToteMenuRole = .normal
  ) -> Self {
    Self(
      title: title, kind: .action(action), isEnabled: isEnabled, isChecked: isChecked, role: role)
  }

  public static func submenu(_ title: String, _ items: [Self], isEnabled: Bool = true) -> Self {
    Self(title: title, kind: .submenu(ToteMenu(items)), isEnabled: isEnabled)
  }

  public static var separator: Self { Self(title: "", kind: .separator) }

  public var submenu: ToteMenu<Action>? {
    if case .submenu(let menu) = kind { menu } else { nil }
  }

  public var rowKind: ToteMenuRowKind {
    switch kind {
    case .action: .item
    case .submenu: .submenu
    case .separator: .separator
    }
  }

  /// The keyboard and the pointer can light it. A disabled row and a
  /// separator are skipped, as in a macOS menu.
  public var canBeLit: Bool { isEnabled && rowKind != .separator }
}

/// One row as the view draws it.
public struct ToteMenuRow: Sendable, Equatable, Identifiable {
  public var id: Int
  public var title: String
  public var kind: ToteMenuRowKind
  public var isEnabled: Bool
  public var isChecked: Bool
  public var isDestructive: Bool
  public var isLit: Bool

  public init(
    id: Int, title: String, kind: ToteMenuRowKind, isEnabled: Bool = true,
    isChecked: Bool = false, isDestructive: Bool = false, isLit: Bool = false
  ) {
    self.id = id
    self.title = title
    self.kind = kind
    self.isEnabled = isEnabled
    self.isChecked = isChecked
    self.isDestructive = isDestructive
    self.isLit = isLit
  }
}

/// One open menu level (the top level or an open submenu) as the view
/// draws it.
public struct ToteMenuLevel: Sendable, Equatable {
  public var rows: [ToteMenuRow]
  /// The row whose submenu is open next to this level.
  public var openRow: Int?

  public init(rows: [ToteMenuRow], openRow: Int? = nil) {
    self.rows = rows
    self.openRow = openRow
  }
}

/// Sizes shared by the layout here and the view in ToteUI. Rows have fixed
/// heights, so the layout knows where each row is without asking the view;
/// only the width is measured from the text.
public enum ToteMenuMetrics {
  public static let rowHeight: CGFloat = 24
  public static let separatorHeight: CGFloat = 11
  /// Above the first row and below the last; also the inset of the lit row
  /// from the menu's sides.
  public static let padding: CGFloat = 5
  public static let minimumWidth: CGFloat = 180
  public static let maximumWidth: CGFloat = 340
  /// A submenu covers this much of its parent's edge, so the two read as
  /// one stack and the pointer crosses no gap between them.
  public static let submenuOverlap: CGFloat = 3
  /// Between the three-dot button and the menu under it.
  public static let anchorGap: CGFloat = 4
  /// Item R7: the press that opened the menu, moved more than this, is a
  /// drag: its release picks the row under it. A click that wobbles less
  /// only opens the menu. It matches `padding`: a menu opened at the
  /// pointer has its first row 5 pt away, so a wobble up to here cannot
  /// reach a row.
  public static let dragToPick: CGFloat = 5
  /// A menu is a small panel: the host's card radius, but never so round
  /// that its first and last rows look cut off.
  public static let maximumCornerRadius: CGFloat = 12

  public static func height(of kinds: [ToteMenuRowKind]) -> CGFloat {
    kinds.reduce(2 * padding) { $0 + (($1 == .separator) ? separatorHeight : rowHeight) }
  }

  /// The menu's corner radius for the host's card radius (DESIGN.md
  /// decision 25): the host's radius up to `maximumCornerRadius`.
  public static func cornerRadius(host: Double) -> CGFloat {
    min(CGFloat(max(host, 0)), maximumCornerRadius)
  }
}

/// Which edges of a menu and its button line up (item R4b). A button at
/// the right end of a panel (the preview's "…") lines up right edges, so
/// its menu stays over the panel and does not hang past it.
public enum ToteMenuAlignment: Sendable, Equatable {
  case leading, trailing
}

public enum ToteMenuSide: Sendable, Equatable {
  case right, left
}

/// Where each level goes on the screen. Screen coordinates as AppKit has
/// them: origin bottom left, y up.
public enum ToteMenuLayout {
  /// Each row's frame inside a level shown at `frame`, from the top.
  public static func rowFrames(_ kinds: [ToteMenuRowKind], in frame: CGRect) -> [CGRect] {
    var top = frame.maxY - ToteMenuMetrics.padding
    return kinds.map { kind in
      let height =
        kind == .separator ? ToteMenuMetrics.separatorHeight : ToteMenuMetrics.rowHeight
      top -= height
      return CGRect(x: frame.minX, y: top, width: frame.width, height: height)
    }
  }

  /// The top level. `anchor` is the right-click point (an empty rect) or
  /// the three-dot button. Below and to the right of it when there is
  /// room, as a macOS context menu opens; else above it, and to the left
  /// of a point (or with right edges lined up under a button). Always kept
  /// on `screen`, so no row is ever off the edge. `.trailing` lines up the
  /// right edges first, and the left edges when the left has no room.
  public static func rootFrame(
    size: CGSize, anchor: CGRect, screen: CGRect, alignment: ToteMenuAlignment = .leading
  ) -> CGRect {
    let isPoint = anchor.width == 0 && anchor.height == 0
    let gap = isPoint ? 0 : ToteMenuMetrics.anchorGap
    var x: CGFloat
    switch alignment {
    case .leading:
      x = anchor.minX
      if x + size.width > screen.maxX { x = anchor.maxX - size.width }
    case .trailing:
      x = anchor.maxX - size.width
      if x < screen.minX { x = anchor.minX }
    }
    var y = anchor.minY - gap - size.height
    if y < screen.minY {
      let above = anchor.maxY + gap
      y = above + size.height <= screen.maxY ? above : y
    }
    return clamped(CGRect(x: x, y: y, width: size.width, height: size.height), to: screen)
  }

  /// A submenu next to its row: first row level with that row, on the
  /// right; on the left when the right has no room (the flip); when neither
  /// side has room, on the side with more, kept on the screen.
  public static func submenuFrame(size: CGSize, parent: CGRect, row: CGRect, screen: CGRect)
    -> (frame: CGRect, side: ToteMenuSide)
  {
    let overlap = ToteMenuMetrics.submenuOverlap
    let right = parent.maxX - overlap
    let left = parent.minX + overlap - size.width
    let side: ToteMenuSide
    if right + size.width <= screen.maxX {
      side = .right
    } else if left >= screen.minX {
      side = .left
    } else {
      side = screen.maxX - parent.maxX >= parent.minX - screen.minX ? .right : .left
    }
    let top = row.maxY + ToteMenuMetrics.padding
    let frame = CGRect(
      x: side == .right ? right : left, y: top - size.height, width: size.width,
      height: size.height)
    return (clamped(frame, to: screen), side)
  }

  /// Every open level, root first. `widths` are the measured widths, one
  /// per level; heights come from the rows.
  public static func frames(
    of levels: [ToteMenuLevel], widths: [CGFloat], anchor: CGRect, screen: CGRect,
    alignment: ToteMenuAlignment = .leading
  ) -> [CGRect] {
    var frames: [CGRect] = []
    for (index, level) in levels.enumerated() {
      let kinds = level.rows.map(\.kind)
      let width = index < widths.count ? widths[index] : ToteMenuMetrics.minimumWidth
      let size = CGSize(width: width, height: ToteMenuMetrics.height(of: kinds))
      guard index > 0 else {
        frames.append(
          rootFrame(size: size, anchor: anchor, screen: screen, alignment: alignment))
        continue
      }
      let parent = levels[index - 1]
      let parentFrame = frames[index - 1]
      let rows = rowFrames(parent.rows.map(\.kind), in: parentFrame)
      guard let open = parent.openRow, open < rows.count else { break }
      frames.append(
        submenuFrame(size: size, parent: parentFrame, row: rows[open], screen: screen).frame)
    }
    return frames
  }

  private static func clamped(_ frame: CGRect, to screen: CGRect) -> CGRect {
    var frame = frame
    frame.origin.x = max(screen.minX, min(frame.minX, screen.maxX - frame.width))
    frame.origin.y = max(screen.minY, min(frame.minY, screen.maxY - frame.height))
    return frame
  }
}
