import AppKit
import SwiftUI
import ToteCore

/// One card on the shelf (DESIGN.md section 3): full-bleed content, a
/// footer with the title, the source-app icon, the age and the `^⌘N`
/// badge; preview and favourite buttons on hover; an accent outline when
/// selected. Draws a `ShelfCard`; every value comes from ToteCore.
struct ShelfCardView: View {
  let card: ShelfCard
  let isSelected: Bool
  let showsButtons: Bool
  let resources: ShelfResources
  var onPreview: () -> Void = {}
  var onFavourite: () -> Void = {}

  private var theme: ShelfTheme { resources.theme }
  private var shape: RoundedRectangle {
    RoundedRectangle(cornerRadius: theme.cardRadius, style: .continuous)
  }

  var body: some View {
    ZStack(alignment: .bottomLeading) {
      content
        .frame(width: theme.cardSize.width, height: theme.cardSize.height)
        .clipped()
      if isFullBleed {
        // Keeps white text readable on a pale colour or a bright photo.
        LinearGradient(
          colors: [.clear, .black.opacity(0.7)], startPoint: .center, endPoint: .bottom)
      }
      footer
    }
    .frame(width: theme.cardSize.width, height: theme.cardSize.height)
    .clipShape(shape)
    .overlay(alignment: .topTrailing) { corner }
    .overlay {
      shape.strokeBorder(
        isSelected ? theme.accent : Color.white.opacity(0.08), lineWidth: isSelected ? 2.5 : 1)
    }
    .contentShape(shape)
  }

  private var isFullBleed: Bool {
    switch card.content {
    case .color(.some), .image(.some): true
    default: false
    }
  }

  // MARK: content

  @ViewBuilder private var content: some View {
    switch card.content {
    case .text(let text):
      plain {
        Text(text)
          .font(.system(size: 13))
          .foregroundStyle(.white.opacity(0.88))
          .lineLimit(6)
      }
    case .code(let code):
      plain {
        Text(code)
          .font(.system(size: 11.5, design: .monospaced))
          .foregroundStyle(.white.opacity(0.85))
          .lineLimit(7)
      }
    case .link(let url):
      plain {
        VStack(alignment: .leading, spacing: 8) {
          Image(systemName: "link")
            .font(.system(size: 18, weight: .semibold))
            .foregroundStyle(.white.opacity(0.7))
          Text(url)
            .font(.system(size: 12))
            .foregroundStyle(.white.opacity(0.6))
            .lineLimit(3)
        }
      }
    case .color(let color?):
      Color(.sRGB, red: color.red, green: color.green, blue: color.blue, opacity: color.alpha)
        .background(Checkerboard())
    case .color(nil):
      symbol("paintpalette")
    case .image(let image?):
      if let picture = resources.thumbnails.thumbnail(for: image) {
        Image(nsImage: picture)
          .resizable()
          .aspectRatio(contentMode: .fill)
      } else {
        symbol("photo")
      }
    case .image(nil):
      symbol("photo")
    case .files(let count):
      symbol(count > 1 ? "doc.on.doc" : "doc", caption: card.caption)
    }
  }

  private func plain(@ViewBuilder _ body: () -> some View) -> some View {
    ZStack(alignment: .topLeading) {
      Color(white: 0.12)
      body()
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 12)
        .padding(.top, 12)
        .padding(.bottom, 44)
    }
  }

  private func symbol(_ name: String, caption: String? = nil) -> some View {
    ZStack {
      Color(white: 0.12)
      VStack(spacing: 6) {
        Image(systemName: name)
          .font(.system(size: 34, weight: .light))
          .foregroundStyle(.white.opacity(0.55))
        if let caption {
          Text(caption)
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(.white.opacity(0.6))
        }
      }
      .padding(.bottom, 24)
    }
  }

  // MARK: footer

  private var footer: some View {
    VStack(alignment: .leading, spacing: 3) {
      if card.showsTitle {
        Text(card.title)
          .font(.system(size: 13, weight: .semibold))
          .foregroundStyle(.white)
          .lineLimit(1)
          .truncationMode(.tail)
      }
      HStack(spacing: 5) {
        if let bundleID = card.sourceAppID, let icon = resources.icons.icon(forBundleID: bundleID) {
          Image(nsImage: icon)
            .resizable()
            .frame(width: 14, height: 14)
            .accessibilityLabel(card.sourceAppName ?? bundleID)
        }
        Text(card.age)
          .font(.system(size: 11))
          // Brighter on a colour or photo, where grey text loses contrast.
          .foregroundStyle(.white.opacity(isFullBleed ? 0.75 : 0.62))
          .lineLimit(1)
        Spacer(minLength: 4)
        // Resting pin and star sit here, not in the top corner, so they
        // never cover the first line of a text, code or link card. On hover
        // the corner's star button shows the favourite instead.
        let showsStar = card.isFavourite && !showsButtons
        if card.isPinned || showsStar {
          HStack(spacing: 4) {
            if card.isPinned { marker("pin.fill", label: "Pinned") }
            if showsStar { marker("star.fill", label: "Favorite") }
          }
          // 6 pt before the badge (the row spacing is 5).
          .padding(.trailing, card.shortcut == nil ? 0 : 1)
        }
        if let shortcut = card.shortcut {
          Text(shortcut)
            .font(.system(size: 10.5, weight: .semibold, design: .rounded))
            .foregroundStyle(.white.opacity(0.9))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(.black.opacity(0.4), in: Capsule())
        }
      }
    }
    .padding(.horizontal, 10)
    .padding(.bottom, 9)
    .frame(width: theme.cardSize.width, alignment: .leading)
  }

  // MARK: hover buttons

  @ViewBuilder private var corner: some View {
    if showsButtons {
      HStack(spacing: 6) {
        CardButton(symbol: "eye", help: "Preview", action: onPreview)
        CardButton(
          symbol: card.isFavourite ? "star.fill" : "star",
          help: card.isFavourite ? "Remove from favorites" : "Add to favorites",
          action: onFavourite)
      }
      .padding(8)
    }
  }

  private func marker(_ symbol: String, label: String) -> some View {
    Image(systemName: symbol)
      .font(.system(size: 10, weight: .semibold))
      .foregroundStyle(.white.opacity(0.7))
      .accessibilityLabel(label)
  }
}

private struct CardButton: View {
  let symbol: String
  let help: String
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      Image(systemName: symbol)
        .font(.system(size: 12, weight: .semibold))
        .foregroundStyle(.white)
        .frame(width: 28, height: 28)
        .background(.black.opacity(0.5), in: Circle())
    }
    .buttonStyle(.plain)
    .help(help)
    .accessibilityLabel(help)
  }
}

/// Shows through a colour with transparency, so `#FF000080` reads as
/// half-transparent red and not as a darker red.
private struct Checkerboard: View {
  var body: some View {
    Canvas { context, size in
      let step: CGFloat = 8
      for row in 0..<Int((size.height / step).rounded(.up)) {
        for column in 0..<Int((size.width / step).rounded(.up))
        where (row + column).isMultiple(of: 2) {
          context.fill(
            Path(
              CGRect(x: CGFloat(column) * step, y: CGFloat(row) * step, width: step, height: step)),
            with: .color(Color(white: 0.75)))
        }
      }
    }
    .background(Color.white)
  }
}
