import AppKit
import SwiftUI
import ToteCore

/// The open shelf (BUILD_PLAN S10, DESIGN.md section 3).
///
/// Row 1: the search field left of the camera, the tool buttons right of
/// it. Row 2: the chips. Then one horizontal row of cards with a day header
/// over the first card of each day, faded at both edges. In the expanded
/// size (S12) the cards are a grid instead (`ShelfGridView`), and the
/// category editor floats over both. It draws `ShelfModel` and sends every
/// click, hover and key there.
public struct ShelfView: View {
  let model: ShelfModel
  /// Width of the camera housing, kept clear in row 1. Zero for the pill.
  let cameraWidth: CGFloat
  let resources: ShelfResources

  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  public init(model: ShelfModel, cameraWidth: CGFloat, resources: ShelfResources) {
    self.model = model
    self.cameraWidth = cameraWidth
    self.resources = resources
  }

  /// Row heights. They add up to `NotchMetrics.openHeight` (300) with the
  /// default card size.
  enum Layout {
    static let topRow: CGFloat = 38
    static let chipRow: CGFloat = 30
    static let header: CGFloat = 16
    static let edgeFade: CGFloat = 20
  }

  /// The caller's readers with the host's look (S16). The card size stays
  /// the caller's; accent, font and radius come from `ShelfModel.theme`, so
  /// a new `settings.theme` redraws the open shelf.
  private var themed: ShelfResources {
    var themed = resources
    themed.theme = ShelfTheme(host: model.theme, cardSize: resources.theme.cardSize)
    return themed
  }

  public var body: some View {
    let theme = themed.theme
    VStack(alignment: .leading, spacing: 0) {
      topRow
        .frame(height: Layout.topRow)
      ChipRow(model: model, theme: theme)
        .frame(height: Layout.chipRow)
        .padding(.top, 4)
      cardArea
        .padding(.top, 10)
        .frame(maxHeight: .infinity, alignment: .top)
        .overlay(alignment: .topTrailing) { headerLine }
    }
    .padding(.horizontal, 16)
    .padding(.bottom, 12)
    .overlay { editorOverlay }
    .environment(\.colorScheme, .dark)
  }

  @ViewBuilder private var editorOverlay: some View {
    if let editor = model.editor {
      ZStack {
        // Dims the shelf; a click on it closes the editor like Esc.
        Color.black.opacity(0.6)
          .contentShape(Rectangle())
          .onTapGesture { model.cancelEditor() }
        CategoryEditorView(model: model, editor: editor, theme: themed.theme)
      }
    }
  }

  /// What shows at the right end of the first day header line: R10's tool
  /// message, then R6's undo bar. Neither covers a card.
  private var headerLine: some View {
    HStack(spacing: 0) {
      toolMessageBar
      undoBar
    }
  }

  /// R10: after a tool use with something to say, until its time runs out.
  /// Same line, height and motion as the undo bar; 8 pt left of it when
  /// both show. Under Reduce Motion it still fades, without moving.
  @ViewBuilder private var toolMessageBar: some View {
    ZStack {
      if let message = model.shownToolMessage {
        ShelfToolMessageBar(message: message, theme: themed.theme)
          .padding(.trailing, model.undo != nil && model.notice == nil ? 8 : 0)
          .offset(y: 6)
          .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(y: -6)))
      }
    }
    .animation(
      reduceMotion
        ? .easeOut(duration: 0.15) : .spring(response: 0.3, dampingFraction: 0.85),
      value: model.shownToolMessage)
  }

  /// R6: after a delete, until its undo window ends. At the right end of
  /// the first day header line ("Today"), in the shelf, the pill and the
  /// expanded view alike, so it never covers a card (UI review round 1:
  /// at the bottom it sat on the card just selected). Under Reduce Motion
  /// it still fades, without moving.
  @ViewBuilder private var undoBar: some View {
    ZStack {
      if let undo = model.undo, model.notice == nil {
        ShelfUndoBar(undo: undo, theme: themed.theme) { model.undoDelete() }
          // The overlay starts at the card area's 10 pt top margin, above
          // the header: 6 pt down puts the bar's centre on the header's
          // text line, 6 pt under the chips and 2 pt above the cards.
          .offset(y: 6)
          .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(y: -6)))
      }
    }
    .animation(
      reduceMotion
        ? .easeOut(duration: 0.15) : .spring(response: 0.3, dampingFraction: 0.85),
      value: model.undo)
  }

  // MARK: row 1

  private var topRow: some View {
    HStack(spacing: 0) {
      HStack(spacing: 8) {
        Image(systemName: "magnifyingglass")
          .font(.system(size: 14, weight: .medium))
          .foregroundStyle(.white.opacity(0.55))
        ShelfSearchField(model: model)
          .frame(height: 22)
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      Color.clear.frame(width: cameraWidth > 0 ? cameraWidth + 24 : 24)
      HStack(spacing: 8) {
        if let quickNote = model.hostActions.quickNote {
          ToolButton(symbol: "square.and.pencil", help: quickNote.label) { model.use(.quickNote) }
        }
        ToolButton(symbol: "text.viewfinder", help: "Capture text") { model.use(.textCapture) }
        ToolButton(symbol: "eyedropper", help: "Pick a color") { model.use(.colorPicker) }
        ToolButton(
          symbol: model.size == .expanded
            ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
          help: model.size == .expanded ? "Collapse" : "Expand"
        ) {
          model.use(.expand)
        }
      }
      .frame(maxWidth: .infinity, alignment: .trailing)
    }
  }

  // MARK: cards

  @ViewBuilder private var cardArea: some View {
    let theme = themed.theme
    if let notice = model.notice {
      // S16: the one-time notice, in the shelf and the expanded view alike.
      NoticeView(notice: notice, theme: theme) { model.dismissNotice() }
    } else {
      switch (model.display, model.size) {
      case (.cards, .shelf):
        cardRow
      case (.cards, .expanded):
        ShelfGridView(model: model, resources: themed)
      case (.loading, .shelf):
        LoadingRow(theme: theme)
      case (.loading, .expanded):
        LoadingGrid(theme: theme)
      case (.empty, _):
        Message(
          symbol: "doc.on.clipboard", title: "Nothing copied yet",
          detail: "Copy text, a link or an image and it shows up here.", theme: theme)
      case (.noResults, _):
        Message(
          symbol: "magnifyingglass", title: "No matches",
          detail: "Try other words, or pick another chip.", theme: theme)
      case (.failed, _):
        Message(
          symbol: "exclamationmark.triangle", title: "Could not load your clips",
          detail: "Close the shelf and open it again.", theme: theme)
      }
    }
  }

  private var cardRow: some View {
    ScrollViewReader { proxy in
      ScrollView(.horizontal, showsIndicators: false) {
        LazyHStack(alignment: .top, spacing: 12) {
          ForEach(model.entries) { entry in
            VStack(alignment: .leading, spacing: 6) {
              Text(entry.sectionTitle ?? " ")
                .font(themed.theme.font(size: 12, weight: .semibold))
                .foregroundStyle(.white.opacity(0.6))
                .frame(height: Layout.header)
                .accessibilityHidden(entry.sectionTitle == nil)
              card(entry.card)
            }
            .id(entry.id)
          }
        }
        .padding(.horizontal, Layout.edgeFade)
      }
      .mask(EdgeFade(width: Layout.edgeFade))
      .padding(.horizontal, -Layout.edgeFade)
      .onChange(of: model.selection) { _, selection in
        guard let selection else { return }
        withAnimation(reduceMotion ? nil : .snappy(duration: 0.25)) {
          proxy.scrollTo(selection, anchor: .center)
        }
      }
    }
  }

  private func card(_ card: ShelfCard) -> some View {
    ShelfCardCell(model: model, card: card, resources: themed)
  }
}

// MARK: - Chips

struct ChipRow: View {
  let model: ShelfModel
  let theme: ShelfTheme

  var body: some View {
    ScrollView(.horizontal, showsIndicators: false) {
      HStack(spacing: 8) {
        ForEach(model.chips) { chip in
          chipView(chip)
        }
      }
    }
    // Many or long category chips run past the right edge: fade them there
    // like the cards, instead of a hard cut through a letter.
    .mask {
      HStack(spacing: 0) {
        Color.black
        LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing)
          .frame(width: ShelfGridView.edgeFade)
      }
    }
  }

  @ViewBuilder private func chipView(_ chip: ShelfChip) -> some View {
    let selected = chip.isSelected(by: model.filter)
    switch chip {
    case .types:
      // Tote's own menu (R4b), under the chip: `ControlMenu.types`. The
      // panel opens it on the press (`NotchPanel.onControlPress`, hold,
      // drag, release); the button's action is for VoiceOver.
      let menu = Self.menu(of: chip, in: model)
      Button {
        menu?.open()
      } label: {
        ChipLabel(
          symbol: "square.grid.2x2", title: selectedKind?.menuTitle, selected: selected,
          theme: theme, isMenu: selectedKind != nil, isLit: menu?.isOpen == true)
      }
      .buttonStyle(.plain)
      .background(ControlMenuAnchorProbe(owner: .types))
      .fixedSize()
      .help("Types")
      .accessibilityAddTraits(.isButton)
      .accessibilityAction(.showMenu) { menu?.open(fromKeyboard: true) }
    case .category(let id, _):
      // The right click reaches its menu (R4b, `ControlMenu.category`)
      // through the panel (`NotchPanel.onRightClick`, the hovered chip).
      let menu = Self.menu(of: chip, in: model)
      Button {
        model.tap(chip)
      } label: {
        ChipLabel(
          symbol: nil, title: chip.title, selected: selected, theme: theme,
          dot: model.categories.first { $0.id == id }?.color.map { Color($0.rgb) })
      }
      .buttonStyle(.plain)
      .background(ControlMenuAnchorProbe(owner: .category(id)))
      .onHover { inside in model.hoverChip(chip, inside: inside) }
      .help(chip.help)
      // The native context menu gave VoiceOver its show-menu action
      // (VO-Shift-M); Tote's menu keeps it, under the chip, first row lit.
      .accessibilityAction(.showMenu) { menu?.open(fromKeyboard: true) }
    default:
      Button {
        model.tap(chip)
      } label: {
        ChipLabel(symbol: chip.symbol, title: chip.title, selected: selected, theme: theme)
      }
      .buttonStyle(.plain)
      .help(chip.help)
    }
  }

  private var selectedKind: ClipKind? {
    if case .kind(let kind) = model.filter { kind } else { nil }
  }

  /// The menu a chip opens (R4b): the types chip's and each category
  /// chip's; the other chips have none.
  static func menu(of chip: ShelfChip, in model: ShelfModel) -> ControlMenuOpener? {
    switch chip {
    case .types: ControlMenuOpener(model: model, owner: .types)
    case .category(let id, _): ControlMenuOpener(model: model, owner: .category(id))
    case .favourites, .screenshots, .all, .newCategory: nil
    }
  }
}

extension ShelfChip {
  fileprivate var symbol: String? {
    switch self {
    case .favourites: "star.fill"
    case .types: "square.grid.2x2"
    case .screenshots: "camera.viewfinder"
    case .newCategory: "plus"
    case .all, .category: nil
    }
  }

  fileprivate var title: String? {
    switch self {
    case .all: "All"
    case .category(_, let name): name
    default: nil
    }
  }

  fileprivate var help: String {
    switch self {
    case .favourites: "Favorites"
    case .types: "Types"
    case .screenshots: "Screenshots"
    case .all: "All"
    case .category(_, let name): name
    case .newCategory: "New category"
    }
  }
}

private struct ChipLabel: View {
  let symbol: String?
  let title: String?
  let selected: Bool
  let theme: ShelfTheme
  /// A small chevron after the title, so a picked kind reads as a menu
  /// choice and not as a category chip with the same name.
  var isMenu = false
  /// A category's colour (S12), as a dot before its name.
  var dot: Color? = nil
  /// The chip's menu is open (R4b review 1): it stays lit, as a macOS
  /// pull-down button does while its menu shows.
  var isLit = false

  /// The chip's fill: white when its filter is on, lighter grey while its
  /// menu is open.
  static func fill(selected: Bool, isLit: Bool) -> Color {
    switch (selected, isLit) {
    case (true, false): .white
    case (true, true): .white.opacity(0.8)
    case (false, false): .white.opacity(0.12)
    case (false, true): .white.opacity(0.3)
    }
  }

  var body: some View {
    HStack(spacing: 5) {
      if let dot {
        Circle()
          .fill(dot)
          .frame(width: 8, height: 8)
          .padding(.trailing, 1)
      }
      if let symbol {
        Image(systemName: symbol)
          .font(.system(size: 12, weight: .semibold))
      }
      if let title {
        Text(title)
          .font(theme.font(size: 13, weight: .semibold))
          .lineLimit(1)
          .truncationMode(.tail)
          // A long category name ends in "…" instead of a chip as wide as
          // the shelf.
          .frame(maxWidth: 180)
          .fixedSize(horizontal: true, vertical: false)
      }
      if isMenu {
        Image(systemName: "chevron.down")
          .font(.system(size: 9, weight: .bold))
      }
    }
    .foregroundStyle(selected ? Color.black : Color.white.opacity(0.85))
    .padding(.horizontal, title == nil ? 0 : 12)
    .frame(minWidth: 30, minHeight: 30)
    .background(Self.fill(selected: selected, isLit: isLit), in: Capsule())
    .contentShape(Capsule())
  }
}

// MARK: - Small parts

private struct ToolButton: View {
  let symbol: String
  let help: String
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      Image(systemName: symbol)
        .font(.system(size: 13, weight: .semibold))
        .foregroundStyle(.white.opacity(0.85))
        .frame(width: 30, height: 30)
        .background(Color.white.opacity(0.12), in: Circle())
        .contentShape(Circle())
    }
    .buttonStyle(.plain)
    .help(help)
    .accessibilityLabel(help)
  }
}

/// Opaque in the middle, clear at both side edges: cards fade out where the
/// row is cut instead of stopping at a hard line.
private struct EdgeFade: View {
  let width: CGFloat

  var body: some View {
    HStack(spacing: 0) {
      LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .trailing)
        .frame(width: width)
      Color.black
      LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing)
        .frame(width: width)
    }
  }
}

/// Grey card shapes while the first page loads. Calm, and it keeps the
/// layout still when the cards arrive.
private struct LoadingRow: View {
  let theme: ShelfTheme

  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      Capsule()
        .fill(Color.white.opacity(0.1))
        .frame(width: 48, height: 10)
        .frame(height: ShelfView.Layout.header)
      // A scroll view takes the width it is given; a plain row of four
      // cards would be wider than the shelf and push the layout sideways.
      // Same edges as the card row, so nothing moves when cards arrive.
      ScrollView(.horizontal, showsIndicators: false) {
        HStack(spacing: 12) {
          ForEach(0..<4, id: \.self) { _ in
            RoundedRectangle(cornerRadius: theme.cardRadius, style: .continuous)
              .fill(Color.white.opacity(0.07))
              .frame(width: theme.cardSize.width, height: theme.cardSize.height)
          }
        }
        .padding(.horizontal, ShelfView.Layout.edgeFade)
      }
      .scrollDisabled(true)
      .mask(EdgeFade(width: ShelfView.Layout.edgeFade))
      .padding(.horizontal, -ShelfView.Layout.edgeFade)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .accessibilityLabel("Loading clips")
  }
}

private struct Message: View {
  let symbol: String
  let title: String
  let detail: String
  let theme: ShelfTheme

  var body: some View {
    VStack(spacing: 8) {
      Image(systemName: symbol)
        .font(.system(size: 26, weight: .light))
        .foregroundStyle(.white.opacity(0.45))
      Text(title)
        .font(theme.font(size: 14, weight: .semibold))
        .foregroundStyle(.white.opacity(0.85))
      Text(detail)
        .font(theme.font(size: 12))
        .foregroundStyle(.white.opacity(0.5))
    }
    .multilineTextAlignment(.center)
    .frame(maxWidth: .infinity, maxHeight: .infinity)
  }
}

/// The one-time notice (S16, DESIGN.md decision 15), in the card area until
/// the user presses "Got it" (or Enter). Every word comes from
/// `ShelfNotice`.
private struct NoticeView: View {
  let notice: ShelfNotice
  let theme: ShelfTheme
  let dismiss: () -> Void

  var body: some View {
    HStack(alignment: .top, spacing: 14) {
      Image(systemName: "doc.on.clipboard")
        .font(.system(size: 22, weight: .regular))
        .foregroundStyle(theme.outline)
        .frame(width: 28)
      VStack(alignment: .leading, spacing: 5) {
        Text(notice.title)
          .font(theme.font(size: 15, weight: .semibold))
          .foregroundStyle(.white)
        ForEach(notice.lines, id: \.self) { line in
          Text(line)
            .font(theme.font(size: 12.5))
            .foregroundStyle(.white.opacity(0.72))
            .fixedSize(horizontal: false, vertical: true)
        }
        Button(action: dismiss) {
          Text(notice.button)
            .font(theme.font(size: 13, weight: .semibold))
            .foregroundStyle(theme.onAccent)
            .padding(.horizontal, 16)
            .frame(height: 28)
            .background(theme.accent, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .padding(.top, 4)
      }
      .frame(maxWidth: 560, alignment: .leading)
    }
    .padding(.horizontal, 18)
    .padding(.vertical, 14)
    .frame(maxWidth: .infinity, alignment: .leading)
    .background(
      Color.white.opacity(0.07),
      in: RoundedRectangle(cornerRadius: theme.cardRadius, style: .continuous)
    )
    // Starts where the day header would: in the pill (shorter than the
    // notch) a long host name or a wide font still leaves room below.
    .padding(.top, ShelfView.Layout.header)
    .frame(maxHeight: .infinity, alignment: .top)
    .accessibilityElement(children: .contain)
  }
}
