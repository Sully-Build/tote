import AppKit
import SwiftUI
import ToteCore

/// What a chip or a preview button opens: its own menu, and nothing else
/// (item R4b, like `CardMenuOpener`). A type that holds its owner, so a
/// control cannot be handed another control's menu without a type change.
struct ControlMenuOpener {
  let model: ShelfModel
  let owner: ControlMenu.Owner

  /// Its menu is open from this control: the control draws lit (R4b
  /// review 1).
  @MainActor var isOpen: Bool { model.isMenuOpen(from: .control(owner)) }

  /// Opens the menu under its control. From the keyboard or VoiceOver, its
  /// first row is lit.
  @MainActor func open(fromKeyboard: Bool = false) {
    model.openControlMenu(owner, at: .control, fromKeyboard: fromKeyboard)
  }
}

/// The preview panel's two menus, both for the clip it shows.
struct PreviewMenuOpeners {
  let actions: ControlMenuOpener
  let categories: ControlMenuOpener

  init(model: ShelfModel, clip: Clip.ID) {
    actions = ControlMenuOpener(model: model, owner: .previewActions(clip))
    categories = ControlMenuOpener(model: model, owner: .previewCategories(clip))
  }
}

/// Marks where a control with a menu is, so its menu can open under it.
/// It takes no clicks and draws nothing.
struct ControlMenuAnchorProbe: NSViewRepresentable {
  let owner: ControlMenu.Owner

  func makeNSView(context: Context) -> ControlMenuAnchorView {
    let view = ControlMenuAnchorView()
    view.owner = owner
    return view
  }

  func updateNSView(_ view: ControlMenuAnchorView, context: Context) {
    view.owner = owner
  }
}

final class ControlMenuAnchorView: NSView {
  var owner: ControlMenu.Owner?

  override func hitTest(_ point: NSPoint) -> NSView? { nil }
  override func isAccessibilityElement() -> Bool { false }

  /// The control on the screen, if this view is in a window.
  var screenFrame: CGRect? {
    guard let window else { return nil }
    return window.convertToScreen(convert(bounds, to: nil))
  }

  /// The part of the control inside every view around it, in window
  /// coordinates (as `MenuAnchorView`: `visibleRect` is not cut to bounds
  /// in a window that is not on screen).
  private var shownFrame: CGRect {
    var frame = convert(bounds, to: nil)
    var outer = superview
    while let view = outer {
      frame = frame.intersection(view.convert(view.bounds, to: nil))
      outer = view.superview
    }
    return frame
  }

  /// The control under `point` (window coordinates) in a window's views:
  /// shown, and in the part inside every view around it (a chip scrolled
  /// under the edge of its row is cut there). The probe takes no clicks,
  /// so the panel asks by place, as for the three dots (R7).
  static func at(_ point: CGPoint, in view: NSView?) -> ControlMenuAnchorView? {
    guard let view, !view.isHidden else { return nil }
    if let probe = view as? ControlMenuAnchorView {
      return probe.owner != nil && probe.shownFrame.contains(point) ? probe : nil
    }
    for subview in view.subviews.reversed() {
      if let found = at(point, in: subview) { return found }
    }
    return nil
  }

  /// The probe of `owner` in a window's views, if that control shows.
  static func find(_ owner: ControlMenu.Owner, in view: NSView?) -> ControlMenuAnchorView? {
    guard let view else { return nil }
    if let probe = view as? ControlMenuAnchorView, probe.owner == owner { return probe }
    for subview in view.subviews {
      if let found = find(owner, in: subview) { return found }
    }
    return nil
  }
}
