import AppKit
import SwiftUI
import ToteCore

/// The preview panel (BUILD_PLAN S11, DESIGN.md section 3): a separate
/// black panel under the shelf with the "move to category" menu and the
/// type chip on top, the large preview in the middle and the details for
/// the kind below. Draws a `ShelfPreview`; every value and every choice
/// comes from ToteCore. Its two menus ("Move to category" and "Send to the
/// app") are Tote's own (item R4b): the buttons only open them
/// (`PreviewMenuOpeners`), and `ControlMenu` holds what they list.
public struct ShelfPreviewView: View {
  let preview: ShelfPreview
  let theme: ShelfTheme
  /// The host actions this clip offers (S16), right of the type chip.
  var actions: [ShelfHostAction] = []
  var onPick: (ShelfHostAction.ID) -> Void = { _ in }
  /// `nil`: the menu buttons open nothing (a preview drawn alone).
  var menus: PreviewMenuOpeners?

  public init(
    preview: ShelfPreview, theme: ShelfTheme, actions: [ShelfHostAction] = [],
    onPick: @escaping (ShelfHostAction.ID) -> Void = { _ in }
  ) {
    self.init(preview: preview, theme: theme, actions: actions, onPick: onPick, menus: nil)
  }

  init(
    preview: ShelfPreview, theme: ShelfTheme, actions: [ShelfHostAction],
    onPick: @escaping (ShelfHostAction.ID) -> Void, menus: PreviewMenuOpeners?
  ) {
    self.preview = preview
    self.theme = theme
    self.actions = actions
    self.onPick = onPick
    self.menus = menus
  }

  enum Layout {
    static let padding: CGFloat = 16
    static let labelWidth: CGFloat = 92
    static let rowHeight: CGFloat = 18
    static let innerRadius: CGFloat = 14
  }

  public var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      topRow
      PreviewBodyView(content: preview.body, theme: theme)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
      if !preview.details.isEmpty || preview.note != nil {
        details
      }
    }
    .padding(Layout.padding)
    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    .background(
      Color.black,
      in: RoundedRectangle(cornerRadius: NotchMetrics.previewRadius, style: .continuous)
    )
    .environment(\.colorScheme, .dark)
  }

  // MARK: top row

  private var topRow: some View {
    HStack(spacing: 8) {
      categoryMenu
      HStack(spacing: 6) {
        Image(systemName: Self.symbol(for: preview.kind))
          .font(.system(size: 11, weight: .semibold))
        Text(preview.typeTitle)
          .font(theme.font(size: 12, weight: .semibold))
      }
      .foregroundStyle(.white.opacity(0.85))
      .padding(.horizontal, 11)
      .frame(height: 28)
      .background(Color.white.opacity(0.12), in: Capsule())
      .accessibilityElement(children: .combine)
      Spacer(minLength: 0)
      hostActions
    }
  }

  /// S16: the host's actions for this clip (DESIGN.md section 5): the
  /// first as labelled buttons, any more in the "Send to the app" menu
  /// (`PreviewHostActions`).
  @ViewBuilder private var hostActions: some View {
    ForEach(PreviewHostActions.buttons(actions)) { action in
      Button {
        onPick(action.id)
      } label: {
        Text(action.label)
          .font(theme.font(size: 12, weight: .semibold))
          .foregroundStyle(.white.opacity(0.9))
          .lineLimit(1)
          .padding(.horizontal, 12)
          .frame(height: 28)
          .background(Color.white.opacity(0.12), in: Capsule())
          .contentShape(Capsule())
      }
      .buttonStyle(.plain)
    }
    if !PreviewHostActions.more(actions).isEmpty {
      Button {
        menus?.actions.open()
      } label: {
        Image(systemName: "ellipsis")
          .font(.system(size: 12, weight: .semibold))
          .foregroundStyle(.white.opacity(0.9))
          .frame(width: 28, height: 28)
          .background(Self.buttonFill(isLit: menus?.actions.isOpen == true), in: Circle())
          .contentShape(Circle())
      }
      .buttonStyle(.plain)
      .background(ControlMenuAnchorProbe(owner: .previewActions(preview.id)))
      .help("More actions")
      .accessibilityLabel("More actions")
      .accessibilityAction(.showMenu) { menus?.actions.open(fromKeyboard: true) }
    }
  }

  /// "Move to category": Tote's own menu under the button (R4b,
  /// `ControlMenu.previewCategories`). Off until the clip's categories are
  /// known, and with no categories.
  private var categoryMenu: some View {
    Button {
      menus?.categories.open()
    } label: {
      Image(systemName: "folder")
        .font(.system(size: 12, weight: .semibold))
        .foregroundStyle(.white.opacity(preview.canMoveToCategory ? 0.85 : 0.35))
        .frame(width: 28, height: 28)
        .background(Self.buttonFill(isLit: menus?.categories.isOpen == true), in: Circle())
        .contentShape(Circle())
    }
    .buttonStyle(.plain)
    .background(ControlMenuAnchorProbe(owner: .previewCategories(preview.id)))
    .fixedSize()
    .disabled(!preview.canMoveToCategory)
    .help("Move to category")
    .accessibilityLabel("Move to category")
    .accessibilityAction(.showMenu) { menus?.categories.open(fromKeyboard: true) }
  }

  /// A menu button's fill: lighter while its menu is open (R4b review 1),
  /// as a macOS pull-down button stays lit.
  static func buttonFill(isLit: Bool) -> Color {
    .white.opacity(isLit ? 0.3 : 0.12)
  }

  // MARK: details

  private var details: some View {
    VStack(alignment: .leading, spacing: 2) {
      ForEach(Array(preview.details.enumerated()), id: \.offset) { _, row in
        HStack(alignment: .firstTextBaseline, spacing: 0) {
          Text(row.label)
            .font(theme.font(size: 12, weight: .medium))
            .foregroundStyle(.white.opacity(0.45))
            .frame(width: Layout.labelWidth, alignment: .leading)
          Text(row.value)
            .font(
              row.monospaced ? .system(size: 12.5, design: .monospaced) : theme.font(size: 12.5)
            )
            .foregroundStyle(.white.opacity(0.9))
            .lineLimit(1)
            .truncationMode(.middle)
            .textSelection(.enabled)
        }
        .frame(height: Layout.rowHeight)
        .accessibilityElement(children: .combine)
      }
      if let note = preview.note {
        Text(note)
          .font(theme.font(size: 11))
          .foregroundStyle(.white.opacity(0.45))
          .lineLimit(1)
          .padding(.top, 2)
      }
    }
  }

  static func symbol(for kind: ClipKind) -> String {
    switch kind {
    case .text: "text.alignleft"
    case .code: "chevron.left.forwardslash.chevron.right"
    case .json: "curlybraces"
    case .link: "link"
    case .image: "photo"
    case .file: "doc"
    case .color: "paintpalette"
    }
  }
}

/// The large preview for one kind.
private struct PreviewBodyView: View {
  let content: PreviewBody
  let theme: ShelfTheme

  private var shape: RoundedRectangle {
    RoundedRectangle(cornerRadius: ShelfPreviewView.Layout.innerRadius, style: .continuous)
  }

  var body: some View {
    switch content {
    case .loading:
      shape.fill(Color.white.opacity(0.06))
        .accessibilityLabel("Loading")
    case .failed:
      message(symbol: "exclamationmark.triangle", text: "Could not load this clip.")
    case .text(let text):
      textBox(text, monospaced: false)
    case .code(let code):
      textBox(code, monospaced: true)
    case .link(let address, let domain):
      panel {
        VStack(alignment: .leading, spacing: 8) {
          Image(systemName: "link")
            .font(.system(size: 18, weight: .semibold))
            .foregroundStyle(.white.opacity(0.7))
          if let domain {
            Text(domain)
              .font(theme.font(size: 20, weight: .semibold))
              .foregroundStyle(.white)
              .lineLimit(1)
          }
          Text(address)
            .font(theme.font(size: 13))
            .foregroundStyle(.white.opacity(0.65))
            .lineLimit(4)
            .textSelection(.enabled)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(16)
      }
    case .color(let color?):
      Color(.sRGB, red: color.red, green: color.green, blue: color.blue, opacity: color.alpha)
        .background(Checkerboard())
        .clipShape(shape)
    case .color(nil):
      message(symbol: "paintpalette", text: "Not a color Tote can read.")
    case .image(let image, let text):
      if let text {
        HStack(spacing: 12) {
          picture(image)
          textBox(text, monospaced: false)
            .frame(maxWidth: .infinity)
        }
      } else {
        picture(image)
      }
    case .files(let names, let more, let picture):
      if let picture {
        // Item R8: the first file's picture above its names.
        VStack(spacing: 12) {
          filePicture(picture)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
          fileNames(names, more: more)
            .frame(height: Self.namesHeight(rows: names.count + (more == nil ? 0 : 1)))
        }
      } else {
        fileNames(names, more: more)
      }
    }
  }

  /// The names list under a file picture shows up to 3 rows (more scroll),
  /// so the picture keeps most of the panel.
  static func namesHeight(rows: Int) -> CGFloat {
    let shown = CGFloat(min(max(rows, 1), 3))
    return 14 * 2 + shown * 17 + (shown - 1) * 6
  }

  private func fileNames(_ names: [String], more: String?) -> some View {
    panel {
      ScrollView(.vertical) {
        VStack(alignment: .leading, spacing: 6) {
          ForEach(Array(names.enumerated()), id: \.offset) { _, name in
            HStack(spacing: 8) {
              Image(systemName: "doc")
                .font(.system(size: 12))
                .foregroundStyle(.white.opacity(0.55))
                .frame(width: 16)
              Text(name)
                .font(theme.font(size: 13))
                .foregroundStyle(.white.opacity(0.9))
                .lineLimit(1)
                .truncationMode(.middle)
            }
          }
          if let more {
            Text(more)
              .font(theme.font(size: 12))
              .foregroundStyle(.white.opacity(0.5))
              .padding(.leading, 24)
          }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
      }
      .scrollIndicators(.automatic)
    }
  }

  /// A content picture fits the space, like an image clip's; an icon (a
  /// folder) sits centred at a fixed size, never blown up.
  @ViewBuilder private func filePicture(_ picture: FilePicture) -> some View {
    switch picture.kind {
    case .content:
      Image(decorative: picture.image, scale: 2)
        .resizable()
        .aspectRatio(contentMode: .fit)
        .clipShape(shape)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    case .icon:
      panel {
        Image(decorative: picture.image, scale: 2)
          .resizable()
          .aspectRatio(contentMode: .fit)
          .frame(width: 96, height: 96)
          .frame(maxWidth: .infinity, maxHeight: .infinity)
      }
    }
  }

  private func panel(@ViewBuilder _ content: () -> some View) -> some View {
    content()
      .background(Color.white.opacity(0.06), in: shape)
      .clipShape(shape)
  }

  private func textBox(_ text: String, monospaced: Bool) -> some View {
    panel {
      ScrollView(.vertical) {
        Text(text)
          .font(monospaced ? .system(size: 12, design: .monospaced) : theme.font(size: 13))
          .foregroundStyle(.white.opacity(0.9))
          .textSelection(.enabled)
          .frame(maxWidth: .infinity, alignment: .topLeading)
          .padding(14)
      }
    }
  }

  @ViewBuilder private func picture(_ image: CGImage?) -> some View {
    if let image {
      Image(decorative: image, scale: 2)
        .resizable()
        .aspectRatio(contentMode: .fit)
        .clipShape(shape)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    } else {
      message(symbol: "photo", text: "No picture to show.")
    }
  }

  private func message(symbol: String, text: String) -> some View {
    panel {
      VStack(spacing: 8) {
        Image(systemName: symbol)
          .font(.system(size: 26, weight: .light))
          .foregroundStyle(.white.opacity(0.45))
        Text(text)
          .font(theme.font(size: 13))
          .foregroundStyle(.white.opacity(0.6))
      }
      .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
  }
}
