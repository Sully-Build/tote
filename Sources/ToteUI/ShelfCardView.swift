import AppKit
import SwiftUI
import ToteCore

/// One card on the shelf (DESIGN.md section 3): full-bleed content, a
/// footer with the title, the source-app icon, the age and the `^⌘N`
/// badge; preview and favourite buttons on hover; an accent outline when
/// selected; the three dots on hover and on the selected card. Draws a
/// `ShelfCard`; every value comes from ToteCore.
struct ShelfCardView: View {
  let card: ShelfCard
  let isSelected: Bool
  let showsButtons: Bool
  let resources: ShelfResources
  /// The host's buttons on this card (R1, `ShelfModel.cardButtons`), drawn
  /// before the eye and star. Each has a symbol.
  var hostButtons: [ShelfHostAction] = []
  /// The three-dot button shows (R3, `ShelfModel.showsMoreButton`): on hover
  /// and on the selected card, where the other buttons are hover only.
  var showsMore: Bool = false
  /// The card's menu, the one its right click opens (`ShelfCardCell`). The
  /// three dots open exactly this, so the two can never list different
  /// entries. No menu, no three dots.
  var moreMenu: CardMenuOpener? = nil
  var onPreview: () -> Void = {}
  var onFavourite: () -> Void = {}
  var onHostButton: (ShelfHostAction.ID) -> Void = { _ in }
  /// A click on a tag label (item R13, `ShelfModel.filterByTag`).
  var onTag: (AutoTag) -> Void = { _ in }
  /// The tag label the pointer starts on. Only the snapshot tests set it:
  /// they cannot move a pointer, and the hover look must be on record.
  var hoveredLabel: AutoTag? = nil

  /// The card colour behind text, code, links and symbols.
  static let surface = Color(white: 0.12)
  /// The hover row's soft left edge on those cards.
  static let rowFade: CGFloat = 12
  /// The fade under the row's backing on those cards.
  static let rowBottomFade: CGFloat = 10

  /// Bumped when the file picture request answers, so the card draws the
  /// answer. The picture itself stays in the shared cache (S18 budget),
  /// not in view state.
  @State private var filePictureAnswers = 0

  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  private var theme: ShelfTheme { resources.theme }
  private var shape: RoundedRectangle {
    RoundedRectangle(cornerRadius: theme.cardRadius, style: .continuous)
  }

  var body: some View {
    ZStack(alignment: .bottomLeading) {
      content
        .frame(width: theme.cardSize.width, height: theme.cardSize.height)
        .clipped()
      if hasFilePicture {
        // A document page is mostly white: a stronger fade keeps the name
        // and age readable on it (R8 UI review 1). File pictures only, so
        // image and colour cards keep their look.
        LinearGradient(
          stops: [
            .init(color: .clear, location: 0.4),
            .init(color: .black.opacity(0.6), location: 0.72),
            .init(color: .black.opacity(0.85), location: 1),
          ], startPoint: .top, endPoint: .bottom)
      } else if isFullBleed {
        // Keeps white text readable on a pale colour or a bright photo.
        LinearGradient(
          colors: [.clear, .black.opacity(0.7)], startPoint: .center, endPoint: .bottom)
      }
      footer
    }
    // The file picture fades in when it arrives, instead of replacing the
    // plain icon in one frame. No fade with Reduce Motion.
    .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: filePictureAnswers)
    .frame(width: theme.cardSize.width, height: theme.cardSize.height)
    .clipShape(shape)
    .overlay(alignment: .topTrailing) { corner }
    .overlay {
      shape.strokeBorder(
        isSelected ? theme.outline : Color.white.opacity(0.08), lineWidth: isSelected ? 2.5 : 1)
    }
    .contentShape(shape)
    // Item R8: the first file's picture, off the main actor and under a
    // time limit. SwiftUI cancels this when the card leaves the screen
    // (scrolled away, shelf closed), which cancels the Quick Look request.
    .task(id: card.firstFileURL) {
      guard let url = card.firstFileURL, let pictures = resources.filePictures else { return }
      if await pictures.load(url, size: .card, clipID: card.id) != nil {
        filePictureAnswers += 1
      }
    }
  }

  private var isFullBleed: Bool {
    switch card.content {
    case .color(.some), .image(.some): true
    case .files(let count): fileLook(count: count).isFullBleed
    default: false
    }
  }

  /// A file card that shows its file's content full-bleed.
  private var hasFilePicture: Bool {
    guard case .files(let count) = card.content else { return false }
    return fileLook(count: count).isFullBleed
  }

  /// What a file card draws (`FileCardLook`, ToteCore): the last answer
  /// for its first file, at once from the cache, or the plain icon.
  private func fileLook(count: Int) -> FileCardLook {
    _ = filePictureAnswers
    let outcome = card.firstFileURL.flatMap { resources.filePictures?.current($0, size: .card) }
    return FileCardLook(fileCount: count, outcome: outcome)
  }

  // MARK: content

  @ViewBuilder private var content: some View {
    switch card.content {
    case .text(let text):
      plain {
        Text(text)
          .font(theme.font(size: 13))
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
            .font(theme.font(size: 12))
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
      let look = fileLook(count: count)
      switch look.face {
      case .symbol(let name):
        symbol(name, caption: card.caption)
      case .icon(let icon):
        fileIcon(icon, caption: card.caption)
      case .picture(let picture):
        filePicture(picture, stack: look.showsStack)
      }
    }
  }

  /// Stack sign geometry (item R8): two card edges peek above the picture.
  enum Stack {
    /// Where the picture starts, below the two edges.
    static let pictureTop: CGFloat = 10
    /// Each edge shows this much above the one in front of it.
    static let step: CGFloat = 5
    /// Each edge is this much narrower on each side than the one in front.
    static let inset: CGFloat = 11
  }

  /// A file's picture, full-bleed like an image card. A stack starts a
  /// little lower, under two card edges, with its count in a capsule: the
  /// "12 files" the plain look writes under its icon.
  private func filePicture(_ picture: CGImage, stack: Bool) -> some View {
    ZStack(alignment: .top) {
      Self.surface
      if stack {
        stackEdge(level: 2, white: 0.3)
        stackEdge(level: 1, white: 0.45)
      }
      Image(decorative: picture, scale: 2)
        .resizable()
        .aspectRatio(contentMode: .fill)
        // Top first: a document's heading and title, not its middle.
        .frame(
          width: theme.cardSize.width,
          height: theme.cardSize.height - (stack ? Stack.pictureTop : 0), alignment: .top
        )
        .clipped()
        .clipShape(
          UnevenRoundedRectangle(
            topLeadingRadius: stack ? theme.cardRadius - 2 : 0,
            topTrailingRadius: stack ? theme.cardRadius - 2 : 0, style: .continuous)
        )
        .padding(.top, stack ? Stack.pictureTop : 0)
    }
    .overlay(alignment: .topLeading) {
      // Hidden under the hover row's buttons, which can span a narrow card;
      // the edges still say it is a stack.
      if stack, !showsButtons, let caption = card.caption {
        HStack(spacing: 4) {
          Image(systemName: "square.stack.fill")
            .font(.system(size: 9.5, weight: .semibold))
          Text(caption)
            .font(theme.font(size: 11, weight: .semibold))
            .lineLimit(1)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 7)
        .frame(height: 20)
        .background(.black.opacity(0.55), in: Capsule())
        .padding(.top, Stack.pictureTop + 8)
        .padding(.leading, 8)
        .accessibilityElement(children: .combine)
      }
    }
  }

  /// One card edge behind a stack's picture. Level 1 is just behind it.
  private func stackEdge(level: CGFloat, white: CGFloat) -> some View {
    RoundedRectangle(cornerRadius: theme.cardRadius - 2 - level * 2, style: .continuous)
      .fill(Color(white: white))
      .frame(
        width: theme.cardSize.width - 2 * level * Stack.inset,
        height: theme.cardRadius * 2
      )
      .padding(.top, Stack.pictureTop - level * Stack.step)
  }

  /// A folder's Finder icon, or the icon of a type Quick Look cannot draw:
  /// the plain look's layout with the real icon in place of the symbol.
  private func fileIcon(_ icon: CGImage, caption: String?) -> some View {
    ZStack {
      Self.surface
      VStack(spacing: 6) {
        Image(decorative: icon, scale: 2)
          .resizable()
          .aspectRatio(contentMode: .fit)
          .frame(width: 64, height: 64)
        if let caption {
          Text(caption)
            .font(theme.font(size: 12, weight: .medium))
            .foregroundStyle(.white.opacity(0.6))
        }
      }
      .padding(.bottom, 24)
    }
  }

  private func plain(@ViewBuilder _ body: () -> some View) -> some View {
    ZStack(alignment: .topLeading) {
      Self.surface
      body()
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 12)
        .padding(.top, 12)
        .padding(.bottom, 44)
    }
  }

  private func symbol(_ name: String, caption: String? = nil) -> some View {
    ZStack {
      Self.surface
      VStack(spacing: 6) {
        Image(systemName: name)
          .font(.system(size: 34, weight: .light))
          .foregroundStyle(.white.opacity(0.55))
        if let caption {
          Text(caption)
            .font(theme.font(size: 12, weight: .medium))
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
          .font(theme.font(size: 13, weight: .semibold))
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
          .font(theme.font(size: 11))
          // Brighter on a colour or photo, where grey text loses contrast.
          .foregroundStyle(.white.opacity(isFullBleed ? 0.75 : 0.62))
          .lineLimit(1)
        if card.tagLabels.isEmpty {
          Spacer(minLength: 4)
        } else {
          tagLabels
        }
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

  /// Item R13: the tag labels after the age. They take only the room the
  /// footer has left after the app icon, the age, the pin and star and the
  /// `^⌘N` badge (`layoutPriority(-1)`: the row sizes those first). When
  /// both labels do not fit, the second goes; when one does not fit, both
  /// go. A label is never cut to "sta…": half a word is no use as a filter.
  private var tagLabels: some View {
    // No gap of its own before the markers and badge: the row's 5 pt
    // spacing is enough, and every point counts on a 240 pt shelf card.
    ViewThatFits(in: .horizontal) {
      HStack(spacing: 3) {
        ForEach(card.tagLabels) { tagLabel($0) }
      }
      if let first = card.tagLabels.first {
        tagLabel(first)
      }
      Color.clear.frame(width: 0, height: 0)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .layoutPriority(-1)
  }

  private func tagLabel(_ label: ShelfTagLabel) -> some View {
    TagLabelButton(
      label: label, onFullBleed: isFullBleed, theme: theme,
      startsHovered: hoveredLabel == label.tag
    ) { onTag(label.tag) }
  }

  // MARK: hover buttons

  /// One row, left to right: the host's buttons (R1), eye and star on
  /// hover, then the three dots (R3), which also show on the selected card.
  /// The three dots open the card's menu, which lists every host action, so
  /// S16's hover "send" menu is gone (R3 decision). At most 5 buttons:
  /// 5 x 28 + 4 x 6 + 2 x 8 = 180 pt, inside the narrowest card (200 pt).
  @ViewBuilder private var corner: some View {
    let more = showsMore ? moreMenu : nil
    if showsButtons || more != nil {
      HStack(spacing: 6) {
        if showsButtons {
          // Icon only: the label is the tooltip and the spoken name, so a
          // long label never changes the row.
          ForEach(hostButtons) { action in
            if let symbol = action.symbol {
              CardButton(symbol: symbol, help: action.label) { onHostButton(action.id) }
            }
          }
          CardButton(symbol: "eye", help: "Preview", action: onPreview)
          CardButton(
            symbol: card.isFavourite ? "star.fill" : "star",
            help: card.isFavourite ? "Remove from favorites" : "Add to favorites",
            action: onFavourite)
        }
        if let more {
          MoreButton(menu: more)
        }
      }
      .modifier(RowBacking(isOn: !isFullBleed))
    }
  }

  private func marker(_ symbol: String, label: String) -> some View {
    Image(systemName: symbol)
      .font(.system(size: 10, weight: .semibold))
      .foregroundStyle(.white.opacity(0.7))
      .accessibilityLabel(label)
  }
}

/// Keeps the hover row readable over text (R1 UI review 1). On a card with
/// the plain surface, the row gets a backing in that same colour, so the
/// first line no longer shows through the translucent circles and their
/// gaps; a 12 pt fade on its left ends the covered word softly, and a
/// 10 pt fade under it lets the next line fade in (UI review 2). The
/// backing is the card's own colour, so where nothing is under the row the
/// card does not change by a pixel. Images and colours keep the bare row:
/// their circles already read on the picture. Both put the buttons 8 pt
/// from the top and trailing edges.
private struct RowBacking: ViewModifier {
  let isOn: Bool

  func body(content: Content) -> some View {
    if isOn {
      content
        // No vertical padding: the backing is as tall as the circles, so it
        // ends above the second text line instead of slicing through it.
        .padding(.horizontal, 3)
        .background(alignment: .leading) {
          // Runs from 12 pt left of the row to the end of the capsule's
          // round left end, so the round corners have no gap above or below.
          GeometryReader { geometry in
            let radius = geometry.size.height / 2
            let width = ShelfCardView.rowFade + radius
            LinearGradient(
              stops: [
                .init(color: ShelfCardView.surface.opacity(0), location: 0),
                .init(color: ShelfCardView.surface, location: ShelfCardView.rowFade / width),
              ], startPoint: .leading, endPoint: .trailing
            )
            .frame(width: width)
            .offset(x: -ShelfCardView.rowFade)
          }
        }
        .background(alignment: .topLeading) {
          // The line under the row fades in below it, not cut at an edge.
          // It also runs under the left end and the left fade, and fades to
          // the left as they do: else the opaque left end would stop in a
          // hard line across the letters below it (UI review 2 check).
          GeometryReader { geometry in
            let width = geometry.size.width + ShelfCardView.rowFade
            LinearGradient(
              colors: [ShelfCardView.surface, ShelfCardView.surface.opacity(0)],
              startPoint: .top, endPoint: .bottom
            )
            .mask {
              LinearGradient(
                stops: [
                  .init(color: .clear, location: 0),
                  .init(color: .black, location: ShelfCardView.rowFade / width),
                ], startPoint: .leading, endPoint: .trailing)
            }
            .frame(width: width, height: ShelfCardView.rowBottomFade)
            .offset(x: -ShelfCardView.rowFade, y: geometry.size.height)
          }
        }
        .background(ShelfCardView.surface, in: Capsule())
        .padding(.top, 8)
        .padding(.trailing, 5)
    } else {
      content.padding(8)
    }
  }
}

/// How a tag label looks at rest and under the pointer (UI review round 1:
/// a resting capsule read as a passive badge, like `^⌘N`, so nobody found
/// the filter). Hover brightens the words and the fill; a press dims the
/// whole label, as macOS buttons do.
struct TagLabelLook: Equatable {
  let textOpacity: Double
  let fillOpacity: Double
  /// On a picture or a colour the fill is black, so the label stays
  /// readable on a pale photo; elsewhere it is white on the dark card.
  let fillIsBlack: Bool

  static let pressedOpacity = 0.7

  init(hovered: Bool, onFullBleed: Bool) {
    fillIsBlack = onFullBleed
    if onFullBleed {
      textOpacity = hovered ? 1.0 : 0.8
      fillOpacity = hovered ? 0.55 : 0.35
    } else {
      textOpacity = hovered ? 0.9 : 0.6
      fillOpacity = hovered ? 0.18 : 0.09
    }
  }
}

/// One tag label (item R13): small grey words in a faint capsule, quieter
/// than the age so the card's content stays first. A button of its own, so
/// its click never reaches the card's click (paste or copy).
private struct TagLabelButton: View {
  let label: ShelfTagLabel
  let onFullBleed: Bool
  let theme: ShelfTheme
  let action: () -> Void
  @State private var isHovered: Bool

  init(
    label: ShelfTagLabel, onFullBleed: Bool, theme: ShelfTheme, startsHovered: Bool = false,
    action: @escaping () -> Void
  ) {
    self.label = label
    self.onFullBleed = onFullBleed
    self.theme = theme
    self.action = action
    _isHovered = State(initialValue: startsHovered)
  }

  var body: some View {
    let look = TagLabelLook(hovered: isHovered, onFullBleed: onFullBleed)
    Button(action: action) {
      Text(label.text)
        // 9.5 pt: "error" and "stack trace" both fit next to "59 min ago"
        // and the badge on a 240 pt shelf card; at 10 pt the second went.
        .font(theme.font(size: 9.5, weight: .medium))
        .foregroundStyle(.white.opacity(look.textOpacity))
        .lineLimit(1)
        .fixedSize()
        .padding(.horizontal, 4)
        .frame(height: 15)
        .background(
          (look.fillIsBlack ? Color.black : Color.white).opacity(look.fillOpacity),
          in: Capsule()
        )
        .contentShape(Capsule())
    }
    .buttonStyle(PressDims())
    .onHover { isHovered = $0 }
    .help("Show only clips tagged \u{201C}\(label.text)\u{201D}")
    .accessibilityLabel("Filter by \(label.text)")
  }
}

/// The plain look, dimmed while the mouse button is down: `.plain` shows
/// almost no press on macOS.
private struct PressDims: ButtonStyle {
  func makeBody(configuration: Configuration) -> some View {
    configuration.label.opacity(configuration.isPressed ? TagLabelLook.pressedOpacity : 1)
  }
}

private struct CardButton: View {
  let symbol: String
  let help: String
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      CardButtonFace(symbol: symbol)
    }
    .buttonStyle(.plain)
    .help(help)
    .accessibilityLabel(help)
  }
}

/// The three dots (R3): open the card's menu, Tote's own black menu (R4a),
/// under the button. It takes the menu by type (`CardMenuOpener`), so it
/// can only open this card's menu, the same one the right click opens
/// (R3 review mutation MB). Opening changes nothing and sends nothing; only
/// a pick does, through the same `ShelfModel` calls as the right click.
/// The menu does not activate Tote, so the app in front keeps focus
/// (AGENTS rule 5).
///
/// A mouse press on the dots opens the menu on the button-down, before
/// this button sees it (`NotchPanel.onMoreButtonPress`, found by the
/// probe's place), so the button can be held and dragged onto a row (item
/// R7). The button's own action stays for VoiceOver's press, and for a
/// press the panel lets through.
struct MoreButton: View {
  static var symbol: String { "ellipsis" }
  static var help: String { "More" }

  let menu: CardMenuOpener

  var body: some View {
    Button {
      menu.open()
    } label: {
      CardButtonFace(symbol: Self.symbol, isVertical: true, isLit: menu.isOpen)
    }
    .buttonStyle(.plain)
    // Where the menu opens: found by this card's id when it opens.
    .background(MenuAnchorProbe(clipID: menu.id))
    .fixedSize()
    .help(Self.help)
    .accessibilityLabel(Self.help)
  }
}

/// The round look of every hover button.
struct CardButtonFace: View {
  let symbol: String
  /// Turns the symbol a quarter turn: `ellipsis` has no vertical form on
  /// macOS 14, so the three dots are the same symbol turned upright.
  var isVertical = false
  /// The button's menu is open (the three dots, R4b review 1): a lighter
  /// circle, as a macOS pull-down button stays lit while its menu shows.
  var isLit = false

  var body: some View {
    Image(systemName: symbol)
      .font(.system(size: 12, weight: .semibold))
      .rotationEffect(isVertical ? .degrees(90) : .zero)
      .foregroundStyle(.white)
      .frame(width: 28, height: 28)
      // Lit: a solid mid grey, which reads as "pressed" on a light picture
      // and on a dark card alike; the white symbol stays readable on it.
      .background(isLit ? Color(white: 0.42).opacity(0.9) : .black.opacity(0.5), in: Circle())
  }
}

/// Shows through a colour with transparency, so `#FF000080` reads as
/// half-transparent red and not as a darker red.
struct Checkerboard: View {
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
