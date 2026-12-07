import CoreGraphics

/// How far the notch is open.
public enum NotchPhase: Sendable, Hashable, CaseIterable {
  /// Matches the camera housing (or a small pill). Nothing to see.
  case closed
  /// The pointer rested on it for the hover delay: grown a little, as a hint
  /// that a click opens it (DESIGN.md section 3).
  case peek
  /// The shelf is showing and the panel can take key focus.
  case open
}

/// Sizes that DESIGN.md section 3 gives in words ("about half the screen
/// wide and 300 pt high", "grows a little"), pinned to numbers here so the
/// UI, the hit test and the tests agree.
public enum NotchMetrics {
  /// Hover growth: 12 pt wider (6 each side), 4 pt taller.
  public static let peekGrowth = CGSize(width: 12, height: 4)
  /// Open height, top of the shape to its bottom edge.
  public static let openHeight: CGFloat = 300
  /// Open width as a share of the screen width.
  public static let openWidthShare: CGFloat = 0.5
  /// Below this the shelf cannot show a search field, the tool buttons and
  /// two cards side by side.
  public static let minimumOpenWidth: CGFloat = 640
  /// Kept clear at each side edge when the minimum does not fit.
  public static let screenMargin: CGFloat = 16

  /// Outward curve at each top corner of the notch shape, closed / peek and
  /// open. This is what makes the shape read as one piece with the menu bar.
  public static let notchFlare: CGFloat = 6
  public static let openNotchFlare: CGFloat = 14
  /// Rounding of the bottom corners of the notch shape.
  public static let notchBottomRadius: CGFloat = 10
  public static let peekNotchBottomRadius: CGFloat = 12
  public static let openNotchBottomRadius: CGFloat = 24

  /// Closed pill: 160 x 20, 2 pt under the menu bar top (or under the
  /// camera housing when the user picks the pill on a notch screen).
  public static let pillSize = CGSize(width: 160, height: 20)
  public static let pillTopInset: CGFloat = 2
  public static let openPillRadius: CGFloat = 24

  /// The preview panel (S11), a separate black panel under the open shelf:
  /// 8 pt narrower on each side, 8 pt below it, 340 pt high, so it reads
  /// as its own panel that belongs to the shelf.
  public static let previewInset: CGFloat = 8
  public static let previewGap: CGFloat = 8
  public static let previewHeight: CGFloat = 340
  /// On a short screen the preview takes the space left down to this
  /// margin. Below this height its picture and details no longer fit, so
  /// there is no preview there.
  public static let previewBottomMargin: CGFloat = 16
  public static let previewMinimumHeight: CGFloat = 160
  public static let previewRadius: CGFloat = 24
}

/// The outline of the shape in one phase, in screen coordinates.
public struct NotchOutline: Equatable, Sendable {
  /// The solid part of the shape. Hit tests and content layout use this.
  public var body: CGRect
  /// Width of the outward curve beside each top corner. Zero for the pill.
  public var flare: CGFloat
  /// Inward rounding of the top corners. Zero for the notch, whose top edge
  /// meets the screen edge.
  public var topCornerRadius: CGFloat
  public var bottomCornerRadius: CGFloat

  public init(body: CGRect, flare: CGFloat, topCornerRadius: CGFloat, bottomCornerRadius: CGFloat) {
    self.body = body
    self.flare = flare
    self.topCornerRadius = topCornerRadius
    self.bottomCornerRadius = bottomCornerRadius
  }

  /// The body plus the flares: everything the shape paints.
  public var bounds: CGRect { body.insetBy(dx: -flare, dy: 0) }
}

/// Where the notch window and its shape sit on one screen, in every phase.
///
/// The window is sized for the open shape and never moves or resizes. Only
/// the shape inside it animates, because resizing an `NSWindow` in step with
/// a SwiftUI spring stutters. Transparent pixels let clicks through, and the
/// window ignores the mouse while closed (see `NotchInteraction`).
public struct NotchGeometry: Equatable, Sendable {
  public let style: NotchStyle
  /// The panel's frame in screen coordinates.
  public let windowFrame: CGRect
  /// The preview panel's window frame (and shape) in screen coordinates,
  /// under the open shelf. `nil` on a screen too short for one.
  public let previewFrame: CGRect?
  private let closed: NotchOutline
  private let peek: NotchOutline
  private let open: NotchOutline

  public static func make(for screen: ScreenInfo, style: NotchStyle) -> NotchGeometry {
    let frame = screen.frame
    let openWidth = min(
      max((frame.width * NotchMetrics.openWidthShare).rounded(), NotchMetrics.minimumOpenWidth),
      frame.width - 2 * NotchMetrics.screenMargin)

    switch (style, screen.notchSize) {
    case (.notch, let notch?):
      let centerX = frame.minX + (screen.auxiliaryTopLeftWidth ?? 0) + notch.width / 2
      let top = frame.maxY
      let closed = NotchOutline(
        body: rect(centerX: centerX, top: top, size: notch),
        flare: NotchMetrics.notchFlare,
        topCornerRadius: 0,
        bottomCornerRadius: NotchMetrics.notchBottomRadius)
      let peek = NotchOutline(
        body: rect(centerX: centerX, top: top, size: grown(notch)),
        flare: NotchMetrics.notchFlare,
        topCornerRadius: 0,
        bottomCornerRadius: NotchMetrics.peekNotchBottomRadius)
      let open = NotchOutline(
        body: rect(
          centerX: centerX, top: top,
          size: CGSize(width: openWidth, height: NotchMetrics.openHeight)),
        flare: NotchMetrics.openNotchFlare,
        topCornerRadius: 0,
        bottomCornerRadius: NotchMetrics.openNotchBottomRadius)
      return NotchGeometry(
        style: .notch, top: top, screenBottom: frame.minY, closed: closed, peek: peek, open: open)

    case (.notch, nil), (.pill, _):
      // Under the camera housing when there is one, so the pill is visible.
      let windowTop = frame.maxY - screen.safeAreaTop
      let top = windowTop - NotchMetrics.pillTopInset
      let centerX = frame.midX
      let pill = NotchMetrics.pillSize
      let peekSize = grown(pill)
      let closed = NotchOutline(
        body: rect(centerX: centerX, top: top, size: pill),
        flare: 0, topCornerRadius: pill.height / 2, bottomCornerRadius: pill.height / 2)
      let peek = NotchOutline(
        body: rect(centerX: centerX, top: top, size: peekSize),
        flare: 0, topCornerRadius: peekSize.height / 2, bottomCornerRadius: peekSize.height / 2)
      let open = NotchOutline(
        body: rect(
          centerX: centerX, top: top,
          size: CGSize(width: openWidth, height: NotchMetrics.openHeight)),
        flare: 0,
        topCornerRadius: NotchMetrics.openPillRadius,
        bottomCornerRadius: NotchMetrics.openPillRadius)
      return NotchGeometry(
        style: .pill, top: windowTop, screenBottom: frame.minY, closed: closed, peek: peek,
        open: open)
    }
  }

  private init(
    style: NotchStyle, top: CGFloat, screenBottom: CGFloat, closed: NotchOutline,
    peek: NotchOutline, open: NotchOutline
  ) {
    self.style = style
    let bounds = open.bounds
    self.windowFrame = CGRect(
      x: bounds.minX, y: bounds.minY, width: bounds.width, height: top - bounds.minY)
    self.closed = closed
    self.peek = peek
    self.open = open

    let previewTop = open.body.minY - NotchMetrics.previewGap
    let height = min(
      NotchMetrics.previewHeight, previewTop - screenBottom - NotchMetrics.previewBottomMargin)
    self.previewFrame =
      height < NotchMetrics.previewMinimumHeight
      ? nil
      : CGRect(
        x: open.body.minX + NotchMetrics.previewInset, y: previewTop - height,
        width: open.body.width - 2 * NotchMetrics.previewInset, height: height)
  }

  public func outline(for phase: NotchPhase) -> NotchOutline {
    switch phase {
    case .closed: closed
    case .peek: peek
    case .open: open
    }
  }

  /// Whether `point` (screen coordinates) is on the shape in `phase`.
  ///
  /// The top edge counts as inside: a pointer pushed against the top of the
  /// screen reports `y == frame.maxY`, which `CGRect.contains` would miss,
  /// and that is exactly where people aim for a notch.
  public func contains(_ point: CGPoint, in phase: NotchPhase) -> Bool {
    let body = outline(for: phase).body
    return point.x >= body.minX && point.x < body.maxX
      && point.y >= body.minY && point.y <= body.maxY
  }

  /// `rect` (screen coordinates) in the window's own space, with the origin
  /// at the top left as SwiftUI lays out.
  public func localRect(_ rect: CGRect) -> CGRect {
    CGRect(
      x: rect.minX - windowFrame.minX,
      y: windowFrame.maxY - rect.maxY,
      width: rect.width,
      height: rect.height)
  }

  private static func grown(_ size: CGSize) -> CGSize {
    CGSize(
      width: size.width + NotchMetrics.peekGrowth.width,
      height: size.height + NotchMetrics.peekGrowth.height)
  }

  private static func rect(centerX: CGFloat, top: CGFloat, size: CGSize) -> CGRect {
    CGRect(
      x: centerX - size.width / 2, y: top - size.height, width: size.width, height: size.height)
  }
}
