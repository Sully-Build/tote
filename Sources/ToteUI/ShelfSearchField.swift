import AppKit
import SwiftUI
import ToteCore

/// The search box: a plain `NSTextField`, not a SwiftUI `TextField`.
///
/// Two AppKit behaviours make SwiftUI's field wrong here. Focusing a text
/// field selects all of its text, so "type to search" (the first key moves
/// focus here, the second follows a moment later) would replace the first
/// letter with the second. And Down, Tab and Enter must reach the shelf, not
/// the field. This field puts the caret at the end when it takes focus,
/// and passes those three keys to `ShelfModel.handle` through the field
/// editor's commands. Japanese and other input methods work as in any
/// text field, since typing itself is never intercepted.
struct ShelfSearchField: NSViewRepresentable {
  let model: ShelfModel

  func makeCoordinator() -> Coordinator { Coordinator(model: model) }

  func makeNSView(context: Context) -> NSTextField {
    let field = FocusReportingField()
    field.onFocus = { [weak coordinator = context.coordinator] in coordinator?.fieldTookFocus() }
    field.isBordered = false
    field.isBezeled = false
    field.drawsBackground = false
    field.focusRingType = .none
    field.font = .systemFont(ofSize: 15)
    field.textColor = .white
    field.lineBreakMode = .byTruncatingTail
    field.cell?.isScrollable = true
    field.cell?.wraps = false
    field.placeholderAttributedString = Self.placeholder(font: .systemFont(ofSize: 15))
    field.delegate = context.coordinator
    field.setAccessibilityLabel("Search clips")
    field.stringValue = model.searchText
    return field
  }

  func updateNSView(_ field: NSTextField, context: Context) {
    context.coordinator.model = model
    // The host's font (S16); read here so a new theme reaches an open field.
    let font = ShelfTheme(host: model.theme).nsFont(size: 15)
    if field.font != font {
      field.font = font
      field.placeholderAttributedString = Self.placeholder(font: font)
    }
    let editor = field.currentEditor() as? NSTextView
    // Never overwrite text while an input method is composing in it.
    if field.stringValue != model.searchText, editor?.hasMarkedText() != true {
      field.stringValue = model.searchText
    }
    // Act only when the model's focus changed, never to undo a click: a
    // click in the field reports `.search` through `fieldTookFocus`.
    guard let window = field.window, context.coordinator.appliedFocus != model.focus else {
      return
    }
    context.coordinator.appliedFocus = model.focus
    let editing = editor != nil && window.firstResponder === editor
    switch model.focus {
    case .search where !editing:
      window.makeFirstResponder(field)
      if let editor = field.currentEditor() {
        editor.selectedRange = NSRange(location: (field.stringValue as NSString).length, length: 0)
      }
    case .cards where editing:
      // The window itself takes the keys, and hands them to the card row
      // (`NotchPanel.onKey`).
      window.makeFirstResponder(nil)
    default:
      break
    }
  }

  static func placeholder(font: NSFont) -> NSAttributedString {
    NSAttributedString(
      string: "Search",
      attributes: [.foregroundColor: NSColor(white: 1, alpha: 0.45), .font: font])
  }

  @MainActor final class Coordinator: NSObject, NSTextFieldDelegate {
    var model: ShelfModel
    /// The focus last put on the window, so updates only act on a change.
    var appliedFocus: ShelfFocus?

    init(model: ShelfModel) {
      self.model = model
    }

    /// A click in the field (or Tab) gave it focus.
    func fieldTookFocus() {
      appliedFocus = .search
      if model.focus != .search { model.focus = .search }
    }

    func controlTextDidChange(_ notification: Notification) {
      guard let field = notification.object as? NSTextField else { return }
      model.searchText = field.stringValue
    }

    func control(
      _ control: NSControl, textView: NSTextView, doCommandBy selector: Selector
    ) -> Bool {
      let key: ShelfKey
      switch selector {
      case #selector(NSResponder.moveDown(_:)): key = .down
      case #selector(NSResponder.insertTab(_:)): key = .tab
      case #selector(NSResponder.insertNewline(_:)): key = .enter
      default: return false
      }
      return model.handle(ShelfKeyPress(key))
    }
  }
}

/// Tells the shelf when a click gives it the keyboard. `NSTextField` has
/// no delegate call for that; editing only begins with the first key.
private final class FocusReportingField: NSTextField {
  var onFocus: (() -> Void)?

  override func becomeFirstResponder() -> Bool {
    let became = super.becomeFirstResponder()
    if became { onFocus?() }
    return became
  }
}
