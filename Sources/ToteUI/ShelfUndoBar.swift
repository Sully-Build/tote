import AppKit
import SwiftUI
import ToteCore

/// "Deleted · Undo" (R6, user decision 1): shows at the right end of the
/// day header line for `ShelfModel.undoWindow` after a delete, in the shelf
/// and the expanded view alike. A view of its own over the cards, so the
/// card row and grid do not change. Every word comes from `ShelfUndo`; the
/// button calls `ShelfModel.undoDelete()`, as Command-Z does.
struct ShelfUndoBar: View {
  let undo: ShelfUndo
  let theme: ShelfTheme
  let action: () -> Void

  /// The pointer is on "Undo".
  @State private var hovered = false

  var body: some View {
    HStack(spacing: 7) {
      Image(systemName: "trash")
        .font(.system(size: 11, weight: .semibold))
        .foregroundStyle(.white.opacity(0.6))
      Text(undo.message)
        .font(theme.font(size: 12, weight: .medium))
        .foregroundStyle(.white.opacity(0.9))
      Text("·")
        .font(theme.font(size: 12, weight: .medium))
        .foregroundStyle(.white.opacity(0.4))
        .accessibilityHidden(true)
      Button(action: action) {
        HStack(spacing: 5) {
          Text(undo.button)
            .font(theme.font(size: 12, weight: .semibold))
            .foregroundStyle(theme.outline)
          Text(undo.shortcut)
            .font(theme.font(size: 10, weight: .medium))
            .foregroundStyle(.white.opacity(0.45))
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(Color.white.opacity(hovered ? 0.10 : 0), in: Capsule())
        .contentShape(Capsule())
      }
      .buttonStyle(.plain)
      .accessibilityLabel(undo.button)
      .onHover { inside in
        guard inside != hovered else { return }
        hovered = inside
        // macOS 14 has no `pointerStyle`: push and pop the hand cursor.
        if inside { NSCursor.pointingHand.push() } else { NSCursor.pop() }
      }
      .onDisappear {
        if hovered { NSCursor.pop() }
      }
    }
    // The button's own padding stands in for part of the bar's on the right.
    .padding(.leading, 12)
    .padding(.trailing, 6)
    .frame(height: 24)
    .background(Color(white: 0.17), in: Capsule())
    .overlay(Capsule().strokeBorder(Color.white.opacity(0.12), lineWidth: 1))
    .fixedSize()
    .accessibilityElement(children: .contain)
  }
}
