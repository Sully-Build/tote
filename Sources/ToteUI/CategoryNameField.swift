import AppKit
import SwiftUI
import ToteCore

/// The category editor's name box: a plain `NSTextField`, not a SwiftUI
/// `TextField` (ENV-6).
///
/// SwiftUI lays out its `TextField` with a height it works out itself, and
/// it sometimes reuses one worked out for an earlier field in another font:
/// the field then sat 1 pt too high or too low (16 pt for an 18 pt font,
/// or the reverse) although the field reported its true height. The
/// snapshots of the editor failed in about 1 test process in 6. A wrapped
/// AppKit view is laid out at the height the view itself reports (like the
/// search box), so the box always sits where its own font puts it.
///
/// It looks and acts like the `TextField` it replaces: the same font,
/// colour and "Name" placeholder; it has the keyboard when the editor
/// opens; Return saves; Esc goes on to the panel, which closes the delete
/// question, then the editor. Every decision stays in `ShelfModel`.
struct CategoryNameField: NSViewRepresentable {
  let model: ShelfModel
  let font: NSFont
  let isEnabled: Bool

  func makeCoordinator() -> Coordinator { Coordinator(model: model) }

  func makeNSView(context: Context) -> NSTextField {
    let field = FocusOnOpenField()
    field.isBordered = false
    field.isBezeled = false
    field.drawsBackground = false
    field.focusRingType = .none
    field.textColor = .white
    field.lineBreakMode = .byClipping
    field.usesSingleLineMode = true
    field.cell?.isScrollable = true
    field.cell?.wraps = false
    field.placeholderString = "Name"
    field.delegate = context.coordinator
    field.setAccessibilityLabel("Category name")
    return field
  }

  func updateNSView(_ field: NSTextField, context: Context) {
    context.coordinator.model = model
    if field.font != font { field.font = font }
    if field.isEnabled != isEnabled { field.isEnabled = isEnabled }
    let name = model.editor?.name ?? ""
    let editor = field.currentEditor() as? NSTextView
    // Never overwrite text while an input method is composing in it.
    if field.stringValue != name, editor?.hasMarkedText() != true {
      field.stringValue = name
    }
  }

  @MainActor final class Coordinator: NSObject, NSTextFieldDelegate {
    var model: ShelfModel

    init(model: ShelfModel) {
      self.model = model
    }

    func controlTextDidChange(_ notification: Notification) {
      guard let field = notification.object as? NSTextField else { return }
      model.setEditorName(field.stringValue)
    }

    func control(
      _ control: NSControl, textView: NSTextView, doCommandBy selector: Selector
    ) -> Bool {
      // Esc is not caught here: the field editor passes it up to the panel
      // (`NotchPanel.cancelOperation`), as it did for the SwiftUI field.
      guard selector == #selector(NSResponder.insertNewline(_:)) else { return false }
      model.saveEditor()
      return true
    }
  }
}

/// Takes the keyboard once, when the editor first puts it in a window, as
/// the editor did with `@FocusState` on appear, with the whole name
/// selected so typing replaces it.
private final class FocusOnOpenField: NSTextField {
  private var focused = false

  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    guard !focused, let window else { return }
    focused = true
    if window.makeFirstResponder(self) { currentEditor()?.selectAll(nil) }
  }

  /// The box is dark in light mode too, where the system caret is dark.
  /// The field editor is the window's, shared with the search box, which
  /// sits on the same dark panel.
  override func becomeFirstResponder() -> Bool {
    let became = super.becomeFirstResponder()
    if became { (currentEditor() as? NSTextView)?.insertionPointColor = .white }
    return became
  }
}
