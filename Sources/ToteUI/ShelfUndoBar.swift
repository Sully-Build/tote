import SwiftUI
import ToteCore

/// "Deleted · Undo" (R6, user decision 1): floats at the bottom of the card
/// area for `ShelfModel.undoWindow` after a delete, in the shelf and the
/// expanded view alike. A view of its own over the cards, so the card row
/// and grid do not change. Every word comes from `ShelfUndo`; the button
/// calls `ShelfModel.undoDelete()`, as Command-Z does.
struct ShelfUndoBar: View {
  let undo: ShelfUndo
  let theme: ShelfTheme
  let action: () -> Void

  var body: some View {
    HStack(spacing: 8) {
      Image(systemName: "trash")
        .font(.system(size: 12, weight: .semibold))
        .foregroundStyle(.white.opacity(0.6))
      Text(undo.message)
        .font(theme.font(size: 13, weight: .medium))
        .foregroundStyle(.white.opacity(0.9))
      Text("·")
        .font(theme.font(size: 13, weight: .medium))
        .foregroundStyle(.white.opacity(0.4))
        .accessibilityHidden(true)
      Button(action: action) {
        HStack(spacing: 6) {
          Text(undo.button)
            .font(theme.font(size: 13, weight: .semibold))
            .foregroundStyle(theme.outline)
          Text(undo.shortcut)
            .font(theme.font(size: 11, weight: .medium))
            .foregroundStyle(.white.opacity(0.45))
        }
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .accessibilityLabel(undo.button)
    }
    .padding(.horizontal, 14)
    .frame(height: 30)
    .background(Color(white: 0.17), in: Capsule())
    .overlay(Capsule().strokeBorder(Color.white.opacity(0.12), lineWidth: 1))
    .fixedSize()
    .accessibilityElement(children: .contain)
  }
}
