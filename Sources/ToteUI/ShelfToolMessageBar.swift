import SwiftUI
import ToteCore

/// The message after a tool (R10, user decision Q15): "Not saved · Tote is
/// paused", "No text found · Try another area". It shows in the header
/// line, at the right end, as the undo bar does (R6), so it never covers a
/// card; with the undo bar up too, it sits just left of it. Every word
/// comes from `ShelfToolMessage`; `ShelfModel` hides it after
/// `toolMessageDuration`.
///
/// Grey, not red, for every tone, as R2b's refused look: a refusal or an
/// empty area is nothing for the user to fix. Only the icon differs.
struct ShelfToolMessageBar: View {
  let message: ShelfToolMessage
  let theme: ShelfTheme

  var body: some View {
    HStack(spacing: 7) {
      Image(systemName: symbol)
        .font(.system(size: 11, weight: .semibold))
        .foregroundStyle(.white.opacity(0.6))
        .accessibilityHidden(true)
      Text(message.title)
        .font(theme.font(size: 12, weight: .medium))
        .foregroundStyle(.white.opacity(0.9))
      Text("·")
        .font(theme.font(size: 12, weight: .medium))
        .foregroundStyle(.white.opacity(0.4))
        .accessibilityHidden(true)
      Text(message.detail)
        .font(theme.font(size: 12))
        .foregroundStyle(.white.opacity(0.6))
    }
    .lineLimit(1)
    .padding(.horizontal, 12)
    .frame(height: 24)
    .background(Color(white: 0.17), in: Capsule())
    .overlay(Capsule().strokeBorder(Color.white.opacity(0.12), lineWidth: 1))
    .fixedSize()
    .accessibilityElement(children: .combine)
  }

  private var symbol: String {
    switch message.tone {
    case .refused: "nosign"
    case .nothingFound: "text.viewfinder"
    case .failed: "exclamationmark.triangle"
    }
  }
}
