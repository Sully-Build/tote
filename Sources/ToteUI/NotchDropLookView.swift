import SwiftUI
import ToteCore

/// What the open notch shows while a drag Tote can take is over it, and
/// for a moment after a refused drop (item R2b). Tote's own look: the black
/// panel, a dashed outline and icon in the host's accent, one line in the
/// host's font. Every word comes from `NotchDropLook.text` and `.detail`.
struct NotchDropLookView: View {
  let look: NotchDropLook
  let theme: ShelfTheme

  var body: some View {
    let refused = look != .target
    // Refused is neutral grey, not a warning colour: nothing went wrong
    // that the user must fix, Tote only does not keep it.
    let tint = refused ? Color.white.opacity(0.5) : theme.accent
    let shape = RoundedRectangle(cornerRadius: theme.cardRadius, style: .continuous)
    VStack(spacing: 10) {
      Image(systemName: refused ? "nosign" : "tray.and.arrow.down")
        .font(.system(size: 28, weight: .regular))
        // A little brighter than the outline, so it reads as "refused",
        // not as disabled (UI review round 1).
        .foregroundStyle(refused ? Color.white.opacity(0.6) : theme.accent)
      VStack(spacing: 4) {
        Text(look.text)
          .font(theme.font(size: 15, weight: .semibold))
          .foregroundStyle(.white.opacity(refused ? 0.7 : 0.92))
        if let detail = look.detail {
          Text(detail)
            .font(theme.font(size: 12))
            .foregroundStyle(.white.opacity(0.5))
        }
      }
    }
    .multilineTextAlignment(.center)
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    // Light enough that the panel still reads as black (UI review round 1).
    .background(tint.opacity(refused ? 0.06 : 0.08), in: shape)
    .overlay {
      shape.strokeBorder(tint.opacity(0.85), style: StrokeStyle(lineWidth: 2, dash: [8, 6]))
    }
    .accessibilityElement(children: .combine)
    .accessibilityLabel([look.text, look.detail].compactMap(\.self).joined(separator: ", "))
  }
}

/// The open notch's content for one screen: the shelf, with the drop look
/// over it while there is one. The shelf stays laid out underneath (hidden),
/// so it shows again as it was, without building its search field anew.
struct NotchContentView: View {
  let shelf: ShelfModel?
  let resources: ShelfResources?
  let cameraWidth: CGFloat
  let look: NotchDropLook?

  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    ZStack {
      if let shelf, let resources {
        ShelfView(model: shelf, cameraWidth: cameraWidth, resources: resources)
          .opacity(look == nil ? 1 : 0)
          .allowsHitTesting(look == nil)
      }
      if let look {
        NotchDropLookView(look: look, theme: theme)
          // Under the top row, which holds the camera housing on a notch.
          .padding(.top, ShelfView.Layout.topRow)
          .padding([.horizontal, .bottom], 16)
          .transition(.opacity)
      }
    }
    .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: look)
  }

  /// The host's accent and font, as the shelf draws them (S16).
  private var theme: ShelfTheme {
    let cardSize = resources?.theme.cardSize ?? ShelfTheme().cardSize
    guard let shelf else { return resources?.theme ?? ShelfTheme() }
    return ShelfTheme(host: shelf.theme, cardSize: cardSize)
  }
}
