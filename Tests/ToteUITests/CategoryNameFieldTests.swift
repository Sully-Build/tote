import AppKit
import SwiftUI
import Testing

@testable import ToteCore
@testable import ToteUI

/// The category editor's name field (S12 behaviour, kept when ENV-6 made it
/// an AppKit field) in a panel that is never shown. Commands go to the
/// field editor directly: no real keyboard, no screen. The same six
/// checks passed on the SwiftUI `TextField` before the change (there with
/// a wait, as SwiftUI gave the focus on a later run loop turn).
@MainActor @Suite struct CategoryNameFieldTests {
  @MainActor struct Rig {
    let model: ShelfModel
    let panel: NotchPanel
    let host: NSView

    var field: NSTextField? {
      Self.fields(in: host).first { $0.placeholderString == "Name" }
    }

    static func fields(in view: NSView) -> [NSTextField] {
      view.subviews.flatMap { sub -> [NSTextField] in
        ((sub as? NSTextField).map { [$0] } ?? []) + fields(in: sub)
      }
    }
  }

  @MainActor final class Escapes {
    var count = 0
  }

  private func rig(_ open: (ShelfModel) -> Void) async -> (Rig, Escapes) {
    let model = ShelfModel(
      source: StaticShelfSource(
        ShelfFixtures.items, categories: ExpandedViewSnapshotTests.categories),
      now: { ShelfFixtures.now }, calendar: ShelfFixtures.calendar)
    model.opened()
    await model.settle()
    let panel = NotchPanel(frame: CGRect(x: 0, y: 0, width: 784, height: 340))
    panel.allowsKey = true
    let escapes = Escapes()
    panel.onEscape = { escapes.count += 1 }
    let host = NSHostingView(
      rootView: ShelfView(model: model, cameraWidth: 0, resources: ShelfFixtures.resources)
        .frame(width: 784, height: 340))
    panel.contentView = host
    open(model)
    // The field takes the keyboard during this layout, with no run loop
    // turn: nothing here waits.
    host.layoutSubtreeIfNeeded()
    return (Rig(model: model, panel: panel, host: host), escapes)
  }

  private func editor(of rig: Rig) -> NSTextView? {
    rig.field?.currentEditor() as? NSTextView
  }

  @Test func theNameFieldHasTheKeyboardWhenTheEditorOpens() async {
    let (rig, _) = await rig { $0.newCategory() }
    defer { rig.panel.contentView = nil }
    #expect(rig.field != nil)
    #expect(editor(of: rig) != nil)
    #expect(rig.panel.firstResponder === editor(of: rig))
  }

  @Test func typingSetsTheName() async {
    let (rig, _) = await rig { $0.newCategory() }
    defer { rig.panel.contentView = nil }
    editor(of: rig)?.insertText("Brand kit", replacementRange: NSRange(location: 0, length: 0))
    #expect(rig.model.editor?.name == "Brand kit")
  }

  @Test func theFieldShowsTheNameBeingEdited() async {
    let (rig, _) = await rig { $0.editCategory(1) }
    defer { rig.panel.contentView = nil }
    #expect(rig.field?.stringValue == "Brand")
    rig.model.setEditorName("Brand kit")
    rig.host.layoutSubtreeIfNeeded()
    #expect(rig.field?.stringValue == "Brand kit")
  }

  @Test func returnSavesTheCategory() async {
    let (rig, _) = await rig { $0.newCategory() }
    defer { rig.panel.contentView = nil }
    editor(of: rig)?.insertText("Brand kit", replacementRange: NSRange(location: 0, length: 0))
    editor(of: rig)?.doCommand(by: #selector(NSResponder.insertNewline(_:)))
    await rig.model.settle()
    #expect(rig.model.editor == nil)
  }

  @Test func escapeGoesToThePanel() async {
    let (rig, escapes) = await rig { $0.newCategory() }
    defer { rig.panel.contentView = nil }
    editor(of: rig)?.doCommand(by: #selector(NSResponder.cancelOperation(_:)))
    #expect(escapes.count == 1)
  }

  @Test func theFieldIsOffDuringTheDeleteQuestion() async {
    let (rig, _) = await rig { $0.deleteCategory(3) }
    defer { rig.panel.contentView = nil }
    #expect(rig.model.editor?.isConfirmingDelete == true)
    #expect(rig.field?.isEnabled == false)
  }

  /// The panel is black in light mode too, where the default caret colour
  /// is dark (UI review round 1).
  @Test func theCaretIsWhite() async {
    let (rig, _) = await rig { $0.newCategory() }
    defer { rig.panel.contentView = nil }
    #expect(editor(of: rig)?.insertionPointColor == .white)
  }

  /// Editing a category starts with its whole name selected, so typing
  /// replaces it (UI review round 1).
  @Test func editingStartsWithTheWholeNameSelected() async {
    let (rig, _) = await rig { $0.editCategory(1) }
    defer { rig.panel.contentView = nil }
    #expect(editor(of: rig)?.string == "Brand")
    #expect(editor(of: rig)?.selectedRange() == NSRange(location: 0, length: 5))
  }

  /// A name the model sets while an input method is still composing must
  /// not replace the composed text (review round 1, finding 1).
  @Test func theModelDoesNotOverwriteTextBeingComposed() async {
    let (rig, _) = await rig { $0.newCategory() }
    defer { rig.panel.contentView = nil }
    let editor = editor(of: rig)
    editor?.setMarkedText(
      "か", selectedRange: NSRange(location: 1, length: 0),
      replacementRange: NSRange(location: 0, length: 0))
    #expect(editor?.hasMarkedText() == true)
    rig.model.setEditorName("x")
    rig.host.layoutSubtreeIfNeeded()
    #expect(editor?.hasMarkedText() == true)
    #expect(editor?.string == "か")
  }
}
