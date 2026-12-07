import CoreGraphics

/// A menu that belongs to a control in the notch, not to a card (item
/// R4b): the types chip, a category chip, and the preview panel's "Send to
/// the app" and "Move to category" buttons. They draw on Tote's own black
/// menu, like the card menu (R4a), in place of the native menus they had.
///
/// One definition per menu is here (`types`, `category(_:)`,
/// `previewActions(_:on:)`, `previewCategories(_:)`), and each pick is one
/// `Command` that runs exactly the call the native menu's button ran
/// (`ShelfModel.perform(_:)`), so the new menus cannot do anything the old
/// ones did not.
public struct ControlMenu: Sendable, Equatable {
  /// Whose menu it is.
  public enum Owner: Sendable, Hashable {
    /// The types chip: a click opens it under the chip.
    case types
    /// A category chip: a right click (or Control-click) opens it at the
    /// pointer, as its native context menu did.
    case category(ClipCategory.ID)
    /// The preview panel's "More actions" button for this clip: the host
    /// actions that do not fit as buttons (S16).
    case previewActions(Clip.ID)
    /// The preview panel's folder button for this clip (S11).
    case previewCategories(Clip.ID)
  }

  /// What a pick runs.
  public enum Command: Sendable, Equatable {
    /// A kind in the types menu, `nil` for "All types":
    /// `ShelfModel.pick(kind:)`.
    case kind(ClipKind?)
    /// "Edit…" on a category chip: `ShelfModel.editCategory(_:)`.
    case editCategory(ClipCategory.ID)
    /// "Delete…" on a category chip: `ShelfModel.deleteCategory(_:)`.
    case deleteCategory(ClipCategory.ID)
    /// A host action for the previewed clip: `ShelfModel.pick(_:on:)`,
    /// with its guard (DESIGN.md decision 5).
    case host(ShelfHostAction.ID, clip: Clip.ID)
    /// A category for the previewed clip:
    /// `ShelfPreviewModel.toggleCategory(_:)`.
    case previewCategory(ClipCategory.ID, clip: Clip.ID)
  }

  /// Where the menu opens.
  public enum Anchor: Sendable, Equatable {
    /// A right click: at the pointer, in screen coordinates.
    case point(CGPoint)
    /// Under the owner's control (a click on it, or VoiceOver's show menu).
    /// The view finds the control on screen.
    case control
  }

  public let owner: Owner
  public let anchor: Anchor
  public internal(set) var state: ToteMenuState<Command>

  // MARK: - The definitions

  /// The types chip (S12), as its native menu: "All types", a separator,
  /// then every kind. The kind that filters the cards now is ticked (user
  /// decision, FINAL); "All types" is not a kind and is never ticked.
  public static func types(checking checked: ClipKind?) -> ToteMenu<Command> {
    ToteMenu(
      [.action("All types", .kind(nil)), .separator]
        + ClipKind.allCases.map {
          .action($0.menuTitle, .kind($0), isChecked: $0 == checked)
        })
  }

  /// The types menu with no kind picked.
  public static var types: ToteMenu<Command> { types(checking: nil) }

  /// Which edges of the menu and its control line up. The preview's "…"
  /// is the last button of the preview's top row, near the panel's right
  /// edge: its menu lines up right edges, so it stays over the preview
  /// (R4b UI review 1). Every other menu lines up left edges.
  public var alignment: ToteMenuAlignment {
    if case .previewActions = owner { .trailing } else { .leading }
  }

  /// A category chip (S12): rename and recolour, or delete.
  public static func category(_ id: ClipCategory.ID) -> ToteMenu<Command> {
    ToteMenu([.action("Edit…", .editCategory(id)), .action("Delete…", .deleteCategory(id))])
  }

  /// The preview's "Send to the app" menu (S16): `actions` are the ones
  /// past the preview's buttons (`PreviewHostActions.more`), in the host's
  /// order.
  public static func previewActions(_ actions: [ShelfHostAction], on clip: Clip.ID)
    -> ToteMenu<Command>
  {
    ToteMenu(actions.map { .action($0.label, .host($0.id, clip: clip)) })
  }

  /// The preview's "Move to category" menu (S11): every category in shelf
  /// order, the clip's own ticked. The native menu also had a grey "No
  /// categories yet" row, but its button is off with no categories
  /// (`ShelfPreview.canMoveToCategory`), so that row could never show; it
  /// is not kept (it would need a pick that does nothing).
  public static func previewCategories(_ preview: ShelfPreview) -> ToteMenu<Command> {
    ToteMenu(
      preview.categories.map {
        .action($0.name, .previewCategory($0.id, clip: preview.id), isChecked: $0.isMember)
      })
  }
}

/// How the preview panel shows the host's actions (S16): the first ones
/// as labelled buttons, the rest in the "Send to the app" menu behind its
/// button, so a long list never pushes the row wider than the panel.
public enum PreviewHostActions {
  public static let buttonLimit = 2

  public static func buttons(_ actions: [ShelfHostAction]) -> [ShelfHostAction] {
    Array(actions.prefix(buttonLimit))
  }

  public static func more(_ actions: [ShelfHostAction]) -> [ShelfHostAction] {
    Array(actions.dropFirst(buttonLimit))
  }
}

/// The open menu, whichever it is: the view draws its levels and reports
/// where it put them.
public enum OpenMenu: Sendable, Equatable {
  case card(CardMenu)
  case control(ControlMenu)

  public var levels: [ToteMenuLevel] {
    switch self {
    case .card(let menu): menu.state.levels
    case .control(let menu): menu.state.levels
    }
  }

  public var alignment: ToteMenuAlignment {
    switch self {
    case .card: .leading
    case .control(let menu): menu.alignment
    }
  }
}

/// A button whose menu opens under it: the three dots of a card, or a
/// control (the types chip, a preview button). It stays lit while its menu
/// is open, and a second press on it closes the menu, as a macOS pull-down
/// button does.
public enum MenuButton: Sendable, Hashable {
  case moreButton(Clip.ID)
  case control(ControlMenu.Owner)
}
