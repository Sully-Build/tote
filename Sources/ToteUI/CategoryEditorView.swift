import SwiftUI
import ToteCore

/// Makes, renames, recolours and deletes a category (BUILD_PLAN S12). It
/// floats over the open notch, inside the same panel: a separate window or
/// an alert would take focus from the app in front (AGENTS.md rule 5).
/// Every decision (name rules, what is written, Esc) is in `ShelfModel`.
struct CategoryEditorView: View {
  let model: ShelfModel
  let editor: CategoryEditor
  let theme: ShelfTheme

  @FocusState private var nameFocused: Bool

  static let width: CGFloat = 340

  var body: some View {
    VStack(alignment: .leading, spacing: 12) {
      Text(editor.title)
        .font(theme.font(size: 13, weight: .semibold))
        .foregroundStyle(.white)
      TextField(
        "Name",
        text: Binding(get: { model.editor?.name ?? "" }, set: { model.setEditorName($0) })
      )
      .textFieldStyle(.plain)
      .font(theme.font(size: 13))
      .foregroundStyle(.white)
      .lineLimit(1)
      .padding(.horizontal, 10)
      .frame(height: 30)
      .background(Color.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
      .focused($nameFocused)
      .onSubmit { model.saveEditor() }
      .disabled(editor.isConfirmingDelete)
      .accessibilityLabel("Category name")
      swatches
      if let problem = editor.problem {
        Text(problem.message)
          .font(theme.font(size: 11.5))
          .foregroundStyle(Color(.sRGB, red: 1, green: 0.58, blue: 0.52, opacity: 1))
          .lineLimit(2)
      }
      buttons
    }
    .padding(14)
    .frame(width: Self.width, alignment: .leading)
    .background(Color(white: 0.09), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    .overlay {
      RoundedRectangle(cornerRadius: 16, style: .continuous)
        .strokeBorder(Color.white.opacity(0.12), lineWidth: 1)
    }
    .onAppear { nameFocused = true }
    .environment(\.colorScheme, .dark)
  }

  private var swatches: some View {
    HStack(spacing: 8) {
      Swatch(color: nil, selected: editor.color == nil) { model.setEditorColor(nil) }
      ForEach(CategoryColor.allCases, id: \.self) { color in
        Swatch(color: color, selected: editor.color == color) { model.setEditorColor(color) }
      }
    }
    .disabled(editor.isConfirmingDelete)
  }

  @ViewBuilder private var buttons: some View {
    if editor.isConfirmingDelete {
      VStack(alignment: .leading, spacing: 10) {
        VStack(alignment: .leading, spacing: 2) {
          // The name on a line of its own, so a long one is cut in the
          // middle and the question mark stays.
          Text("Delete “\(categoryName)”?")
            .font(theme.font(size: 12, weight: .semibold))
            .foregroundStyle(.white)
            .lineLimit(1)
            .truncationMode(.middle)
          Text("Its clips stay in your history.")
            .font(theme.font(size: 12))
            .foregroundStyle(.white.opacity(0.7))
            .lineLimit(1)
        }
        HStack(spacing: 8) {
          Spacer()
          EditorButton(title: "Keep", style: .plain, theme: theme) { model.escape() }
          EditorButton(title: "Delete", style: .destructive, theme: theme) { model.confirmDelete() }
        }
      }
    } else {
      HStack(spacing: 8) {
        if editor.canDelete {
          EditorButton(title: "Delete…", style: .plain, theme: theme) { model.askToDelete() }
        }
        Spacer()
        EditorButton(title: "Cancel", style: .plain, theme: theme) { model.cancelEditor() }
        EditorButton(
          title: editor.canDelete ? "Save" : "Create",
          style: .primary(theme.accent, text: theme.onAccent), theme: theme
        ) { model.saveEditor() }
      }
    }
  }

  /// The name as stored, not as typed: the question is about the category
  /// that will go.
  private var categoryName: String {
    guard case .edit(let id) = editor.mode else { return editor.name }
    return model.categories.first { $0.id == id }?.name ?? editor.name
  }
}

private struct Swatch: View {
  let color: CategoryColor?
  let selected: Bool
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      ZStack {
        if let color {
          Circle().fill(Color(color.rgb))
        } else {
          Circle().strokeBorder(Color.white.opacity(0.45), lineWidth: 1.5)
          Rectangle()
            .fill(Color.white.opacity(0.45))
            .frame(width: 1.5, height: 14)
            .rotationEffect(.degrees(45))
        }
      }
      .frame(width: 20, height: 20)
      .padding(3)
      .overlay {
        Circle().strokeBorder(Color.white.opacity(selected ? 0.9 : 0), lineWidth: 2)
      }
      .contentShape(Circle())
    }
    .buttonStyle(.plain)
    .help(color?.title ?? "No color")
    .accessibilityLabel(color?.title ?? "No color")
    .accessibilityAddTraits(selected ? .isSelected : [])
  }
}

private struct EditorButton: View {
  enum Style {
    case plain
    /// The accent fill and its readable text colour (S16 contrast guard).
    case primary(Color, text: Color)
    case destructive
  }

  let title: String
  let style: Style
  var theme = ShelfTheme()
  let action: () -> Void

  var body: some View {
    Button(action: action) {
      Text(title)
        .font(theme.font(size: 12.5, weight: .semibold))
        .foregroundStyle(foreground)
        .padding(.horizontal, 12)
        .frame(height: 26)
        .background(background, in: Capsule())
        .contentShape(Capsule())
    }
    .buttonStyle(.plain)
  }

  private var foreground: Color {
    switch style {
    case .plain: .white.opacity(0.85)
    case .primary(_, let text): text
    case .destructive: .white
    }
  }

  private var background: Color {
    switch style {
    case .plain: .white.opacity(0.12)
    case .primary(let accent, _): accent
    case .destructive: Color(.sRGB, red: 0.85, green: 0.25, blue: 0.27, opacity: 1)
    }
  }
}

extension Color {
  /// A ToteCore colour in SwiftUI.
  init(_ color: ShelfColor) {
    self.init(
      .sRGB, red: color.red, green: color.green, blue: color.blue, opacity: color.alpha)
  }
}
