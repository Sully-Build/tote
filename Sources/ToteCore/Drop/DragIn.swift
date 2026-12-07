// The way a drag is noticed before it reaches the notch (a global
// mouse-dragged monitor plus the drag pasteboard's change count, both free
// of any permission) was learned from NotchDrop (Lakr233, MIT). No code was
// copied.
import CoreGraphics

/// A drag in flight, as the notch sees it before any drop: its type list
/// only, never its data (AGENTS.md rule 7).
public struct DragSnapshot: Equatable, Sendable {
  /// The types of each dragged item, in item order.
  public var itemTypes: [[PasteboardType]]
  /// The drag started in a Tote window: a card dragged out of the shelf
  /// (S13). It must never open a drop target or be stored again.
  public var fromTote: Bool

  public init(itemTypes: [[PasteboardType]], fromTote: Bool) {
    self.itemTypes = itemTypes
    self.fromTote = fromTote
  }
}

/// When a drag opens the notch as a drop target (item R2b). Pure rules,
/// with table tests.
public enum DragIn {
  /// "Near" the notch: the closed notch or pill, grown by this much to the
  /// left, the right and below. RESEARCH.md: NotchDrop opens within about
  /// 32 px. Wide enough to catch a drag aimed at a 184 pt notch; narrow
  /// enough that a drag along the menu bar to another app does not open it.
  public static let nearMargin: CGFloat = 32

  /// File promise types: Photos, Mail attachments, some web images. R2a
  /// does not read promises (user decision: refused for now), but such a
  /// drag still opens the target, so the drop can show it is refused.
  static let promiseTypes: Set<PasteboardType> = [
    PasteboardType("com.apple.pasteboard.promised-file-url"),
    PasteboardType("com.apple.pasteboard.promised-file-content-type"),
    PasteboardType("com.apple.NSFilePromiseItemMetaData"),
    PasteboardType("Apple files promise pasteboard type"),
  ]

  /// Whether a drag opens the notch as a drop target: it carries a file,
  /// an image or text Tote keeps (`DropIntake.kind(of:)`), or a file
  /// promise, and it did not start in Tote. A drag with nothing Tote can
  /// take (an app's private type, a colour, nothing) must not open it.
  ///
  /// Pause, rule 6 types and the ignore list do not stop it opening: those
  /// are refused at the drop, which shows the refused look. A drop target
  /// that never opened would look broken.
  public static func opensTarget(_ drag: DragSnapshot) -> Bool {
    guard !drag.fromTote else { return false }
    if DropIntake.kind(of: drag.itemTypes) != nil { return true }
    return drag.itemTypes.joined().contains(where: promiseTypes.contains)
  }

  /// The zone around the closed shape, in screen coordinates.
  public static func zone(of geometry: NotchGeometry) -> CGRect {
    let body = geometry.outline(for: .closed).body
    return CGRect(
      x: body.minX - nearMargin, y: body.minY - nearMargin,
      width: body.width + 2 * nearMargin, height: body.height + nearMargin)
  }

  /// Whether `point` is near the closed shape. The top edge counts as
  /// inside, as in `NotchGeometry.contains`: a pointer pushed against the
  /// top of the screen reports `y == maxY`.
  public static func isNear(_ point: CGPoint, to geometry: NotchGeometry) -> Bool {
    let zone = zone(of: geometry)
    return point.x >= zone.minX && point.x < zone.maxX && point.y >= zone.minY
      && point.y <= zone.maxY
  }

  /// Every type the drop target registers for. AppKit sends a drag to a
  /// view only when the view registered at least one of its types, so
  /// these are every type that can open the target.
  public static let registeredTypes: [PasteboardType] = {
    let all =
      [DropIntake.fileURLType] + DropIntake.imageTypes.sorted { $0.rawValue < $1.rawValue }
      + DropIntake.textTypes.sorted { $0.rawValue < $1.rawValue }
      + promiseTypes.sorted { $0.rawValue < $1.rawValue }
    var seen: Set<PasteboardType> = []
    return all.filter { seen.insert($0).inserted }
  }()
}
