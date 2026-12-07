import AppKit
import SwiftUI
import ToteCore

/// The card menu's panels (item R4a): one small panel per open level, the
/// top level at the anchor and each submenu beside its row.
///
/// Its own panels, not drawn inside the notch panel: the notch window is
/// clear outside the shelf's shape and takes the mouse only on the shape
/// (`NotchInteraction.acceptsMouse`), so a menu hanging below the shelf, or
/// a submenu past its side, would let clicks fall through to the app
/// underneath. A panel per level is exactly the size of its menu, so no
/// clear part of it can catch a click meant for something else.
///
/// The panels are `NotchPanel`s: non-activating, so the app in front stays
/// active (AGENTS.md rule 5). They may become key only while the shelf may
/// (`NotchModel.allowsKey`, B1), and `holdsKeyFocus` counts them, so a
/// paste waits for them like for the shelf panel.
@MainActor final class ToteMenuWindows {
  /// Shows, hides and fades a panel. Tests pass one that does nothing, so
  /// no window reaches the screen.
  struct Presenter {
    var show: @MainActor (NSWindow) -> Void
    var hide: @MainActor (NSWindow) -> Void
    /// Fades a closing panel out, then calls `done` (which hides it).
    var fadeOut: @MainActor (NSWindow, _ done: @escaping @MainActor () -> Void) -> Void

    static let fadeDuration: TimeInterval = 0.15

    static let screen = Presenter(
      show: { window in
        // Replaces a fade still running on this panel.
        NSAnimationContext.runAnimationGroup { context in
          context.duration = 0
          window.animator().alphaValue = 1
        }
        window.orderFrontRegardless()
      },
      hide: { $0.orderOut(nil) },
      fadeOut: { window, done in
        // No fade with Reduce Motion, and none for a key panel: a paste
        // waits until no Tote panel is key (B1), so it goes at once.
        guard window.isVisible, !window.isKeyWindow,
          !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        else { return done() }
        NSAnimationContext.runAnimationGroup { context in
          context.duration = fadeDuration
          window.animator().alphaValue = 0
        } completionHandler: {
          MainActor.assumeIsolated { done() }
        }
      })
  }

  private let presenter: Presenter
  private let isKey: @MainActor (NSWindow) -> Bool
  private(set) var panels: [NotchPanel] = []
  private var contents: [ToteMenuContentView] = []
  private(set) var shownCount = 0
  /// Bumped by every show and close: a fade that ends after the menu
  /// opened again must not hide it.
  private var generation = 0
  /// Measured widths by level content, so a highlight change does not
  /// measure again.
  private var widths: [WidthKey: CGFloat] = [:]
  /// Keys typed while a menu panel is key (after a click in it).
  var onKeyFirst: ((ShelfKeyPress) -> Bool)?
  var onEscape: (() -> Void)?

  init(
    presenter: Presenter = .screen,
    isKey: @escaping @MainActor (NSWindow) -> Bool = { $0.isKeyWindow }
  ) {
    self.presenter = presenter
    self.isKey = isKey
  }

  /// A menu panel is key: a Cmd+V posted now would reach Tote (B1).
  var holdsKeyFocus: Bool { panels.contains { isKey($0) } }

  /// Shows every open level and returns their frames, root first.
  @discardableResult
  func show(
    _ levels: [ToteMenuLevel], anchor: CGRect, screen: CGRect,
    alignment: ToteMenuAlignment = .leading, theme: ShelfTheme,
    cornerRadius: CGFloat, allowsKey: Bool, onPress: @escaping (_ level: Int, _ row: Int) -> Void
  ) -> [CGRect] {
    let widths = levels.map { width(of: $0, theme: theme, cornerRadius: cornerRadius) }
    let frames = ToteMenuLayout.frames(
      of: levels, widths: widths, anchor: anchor, screen: screen, alignment: alignment)
    generation += 1
    while panels.count < frames.count { addPanel() }
    for (index, frame) in frames.enumerated() {
      let panel = panels[index]
      contents[index].update(
        ToteMenuLevelView(
          level: levels[index], theme: theme, cornerRadius: cornerRadius, width: frame.width))
      contents[index].onPress = { row in onPress(index, row) }
      panel.allowsKey = allowsKey
      panel.ignoresMouseEvents = false
      if panel.frame != frame { panel.setFrame(frame, display: true) }
      presenter.show(panel)
    }
    for panel in panels.dropFirst(frames.count) { hidePanel(panel) }
    shownCount = frames.count
    return frames
  }

  /// Closes the menu: at once it may no longer take key or the mouse, then
  /// it fades out over 0.15 s (UI review round 1; as a macOS menu after a
  /// pick) and hides. A submenu closing while the menu stays open goes at
  /// once, in `show`.
  func hide() {
    guard shownCount > 0 else { return }
    shownCount = 0
    generation += 1
    let closing = generation
    for panel in panels {
      panel.allowsKey = false
      panel.ignoresMouseEvents = true
      presenter.fadeOut(panel) { [weak self, weak panel] in
        guard let self, let panel, self.generation == closing else { return }
        self.presenter.hide(panel)
      }
    }
  }

  private func hidePanel(_ panel: NotchPanel) {
    panel.allowsKey = false
    presenter.hide(panel)
  }

  private func addPanel() {
    let panel = NotchPanel(frame: CGRect(x: 0, y: 0, width: 10, height: 10))
    // Above the notch and its preview, which it may cover.
    panel.level = NSWindow.Level(rawValue: panel.level.rawValue + 1)
    // The menu takes the mouse everywhere on it, so a click never falls
    // through to the shelf or the app below.
    panel.ignoresMouseEvents = false
    // A window shadow follows the panel's rounded black shape.
    panel.hasShadow = true
    panel.becomesKeyOnlyIfNeeded = true
    panel.onKeyFirst = { [weak self] press in self?.onKeyFirst?(press) ?? false }
    panel.onEscape = { [weak self] in self?.onEscape?() }
    let content = ToteMenuContentView(
      level: ToteMenuLevelView(level: ToteMenuLevel(rows: []), theme: ShelfTheme(), cornerRadius: 0)
    )
    panel.contentView = content
    panels.append(panel)
    contents.append(content)
  }

  private struct WidthKey: Hashable {
    let titles: [String]
    let kinds: [ToteMenuRowKind]
    let font: String?
  }

  private func width(of level: ToteMenuLevel, theme: ShelfTheme, cornerRadius: CGFloat) -> CGFloat {
    let key = WidthKey(
      titles: level.rows.map(\.title), kinds: level.rows.map(\.kind), font: theme.fontFamily)
    if let known = widths[key] { return known }
    let measured = Self.measure(level, theme: theme, cornerRadius: cornerRadius)
    widths[key] = measured
    return measured
  }

  /// The menu's own width, between the minimum and maximum widths (a long
  /// category name is cut with "…").
  static func measure(_ level: ToteMenuLevel, theme: ShelfTheme, cornerRadius: CGFloat) -> CGFloat {
    let host = NSHostingView(
      rootView: ToteMenuLevelView(level: level, theme: theme, cornerRadius: cornerRadius))
    let width = host.fittingSize.width.rounded(.up)
    return min(max(width, ToteMenuMetrics.minimumWidth), ToteMenuMetrics.maximumWidth)
  }
}

/// What the three-dot button opens: this card's menu, and nothing else
/// (R3 review mutation MB). A type, not a closure or a generic view, so
/// the button cannot be handed a different menu without a type change. The
/// right click opens the same menu through `ShelfModel.rightClick`.
struct CardMenuOpener {
  let model: ShelfModel
  let id: Clip.ID

  /// Opens the card menu at this card's three dots. From the keyboard or
  /// VoiceOver, its first row is lit.
  /// This card's menu is open from its dots: they draw lit (R4b review 1).
  @MainActor var isOpen: Bool { model.isMenuOpen(from: .moreButton(id)) }

  @MainActor func open(fromKeyboard: Bool = false) {
    model.openCardMenu(for: id, at: .moreButton, fromKeyboard: fromKeyboard)
  }
}

/// Marks where a card's three dots are, so the menu can open under them.
/// It takes no clicks and draws nothing.
struct MenuAnchorProbe: NSViewRepresentable {
  let clipID: Clip.ID

  func makeNSView(context: Context) -> MenuAnchorView {
    let view = MenuAnchorView()
    view.clipID = clipID
    return view
  }

  func updateNSView(_ view: MenuAnchorView, context: Context) {
    view.clipID = clipID
  }
}

final class MenuAnchorView: NSView {
  var clipID: Clip.ID = 0

  override func hitTest(_ point: NSPoint) -> NSView? { nil }
  override func isAccessibilityElement() -> Bool { false }

  /// The part of the dots inside every view around them, in window
  /// coordinates. `visibleRect` is not used: in a window that is not on
  /// screen it is not cut to the view's own bounds.
  private var shownFrame: CGRect {
    var frame = convert(bounds, to: nil)
    var outer = superview
    while let view = outer {
      frame = frame.intersection(view.convert(view.bounds, to: nil))
      outer = view.superview
    }
    return frame
  }

  /// The three dots on the screen, if this view is in a window.
  var screenFrame: CGRect? {
    guard let window else { return nil }
    return window.convertToScreen(convert(bounds, to: nil))
  }

  /// The three dots under `point` (window coordinates) in a window's
  /// views: shown, and in the part inside every view around them (a card
  /// scrolled under the edge of its row is cut there), as AppKit's own hit
  /// test would find it. The probe takes no clicks itself, so the panel
  /// asks by place (item R7).
  static func at(_ point: CGPoint, in view: NSView?) -> MenuAnchorView? {
    guard let view, !view.isHidden else { return nil }
    if let probe = view as? MenuAnchorView {
      return probe.shownFrame.contains(point) ? probe : nil
    }
    for subview in view.subviews.reversed() {
      if let found = at(point, in: subview) { return found }
    }
    return nil
  }

  /// The probe of `clip` in a window's views, if that card shows.
  static func find(_ clip: Clip.ID, in view: NSView?) -> MenuAnchorView? {
    guard let view else { return nil }
    if let probe = view as? MenuAnchorView, probe.clipID == clip { return probe }
    for subview in view.subviews {
      if let found = find(clip, in: subview) { return found }
    }
    return nil
  }
}
