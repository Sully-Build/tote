import Foundation

/// What a card's right-click menu shows (S12). The view draws it; every
/// title and tick is decided here.
public struct ShelfCardMenu: Sendable, Equatable {
  public struct Category: Sendable, Equatable, Identifiable {
    public var id: ClipCategory.ID
    public var name: String
    public var color: CategoryColor?
    /// Ticked: the clip is in this category, and picking it takes it out.
    public var isMember: Bool

    public init(id: ClipCategory.ID, name: String, color: CategoryColor?, isMember: Bool) {
      self.id = id
      self.name = name
      self.color = color
      self.isMember = isMember
    }
  }

  public var pinTitle: String
  public var favouriteTitle: String
  /// Every category in shelf order, ticked where the clip is in it.
  public var categories: [Category]
  /// The host actions this card offers now, in the host's order (S16).
  public var hostActions: [ShelfHostAction] = []
  /// The "Paste As" submenu (audit finding 2). Empty for a card with no
  /// text to change (an image, files), where a variant would write nothing.
  public var pasteOptions: [PasteOption] = []
  /// The shelf can delete clips (R6), so the menu ends with Delete.
  public var canDelete = false

  /// One entry of "Paste As". Picking it calls `ShelfModel.paste(_:as:)`.
  public struct PasteOption: Sendable, Equatable {
    public var variant: PasteVariant
    public var title: String

    public init(variant: PasteVariant, title: String) {
      self.variant = variant
      self.title = title
    }

    /// Every variant but the original, which a click or Enter already
    /// pastes. US spelling, like the menu's "Favorites".
    public static let all: [PasteOption] = [
      .init(variant: .plainText, title: "Plain Text"),
      .init(variant: .uppercase, title: "Uppercase"),
      .init(variant: .lowercase, title: "Lowercase"),
      .init(variant: .capitalised, title: "Capitalized"),
    ]

    /// Kinds whose clips are text: a text variant of them writes something.
    static func offered(for kind: ClipKind) -> [PasteOption] {
      switch kind {
      case .text, .link, .color, .code, .json: all
      case .image, .file: []
      }
    }
  }

  /// One entry of the menu, in the order the view draws it (S16 review
  /// round 3: the composition is decided here, not in the view).
  public enum Item: Sendable, Equatable {
    /// Sends the clip to the host, through `ShelfModel.pick` and its guard.
    case host(ShelfHostAction)
    case pin(title: String)
    case favourite(title: String)
    case divider
    /// The "Paste As" submenu: `pasteOptions`.
    case pasteAs
    /// The "Categories" submenu: `categories` plus "New Category…".
    case categories
    /// Deletes the clip, with Undo (R6). Through `ShelfModel.delete`.
    case delete(title: String)
  }

  /// The host's actions for the card first, then Paste As, each followed
  /// by a divider only when it shows; then Pin, Favorite, a divider and
  /// Categories; then, last and in a group of its own, Delete (R6), so it
  /// is never hit by a slip from the entry above.
  public var items: [Item] {
    let host = hostActions.map(Item.host)
    let pasteAs: [Item] = pasteOptions.isEmpty ? [] : [.pasteAs]
    let delete: [Item] = canDelete ? [.divider, .delete(title: "Delete")] : []
    return host + (host.isEmpty ? [] : [.divider]) + pasteAs + (pasteAs.isEmpty ? [] : [.divider])
      + [.pin(title: pinTitle), .favourite(title: favouriteTitle), .divider, .categories]
      + delete
  }
}

/// Categories, pins and favourites (BUILD_PLAN S12). Every change writes to
/// the source and then loads again, so the cards and chips always show what
/// the store holds.
extension ShelfModel {
  // MARK: - The editor

  /// The "+" chip, or "New category…" on a card (`adding` that card).
  public func newCategory(adding clip: Clip.ID? = nil) {
    editor = CategoryEditor(mode: .create(adding: clip))
  }

  /// "Edit…" on a category chip: rename and recolour.
  public func editCategory(_ id: ClipCategory.ID) {
    guard let category = categories.first(where: { $0.id == id }) else { return }
    editor = CategoryEditor(mode: .edit(id), name: category.name, color: category.color)
  }

  /// "Delete…" on a category chip: the editor, already asking.
  public func deleteCategory(_ id: ClipCategory.ID) {
    editCategory(id)
    askToDelete()
  }

  public func setEditorName(_ name: String) {
    guard editor != nil else { return }
    editor?.name = name
    editor?.problem = nil
  }

  public func setEditorColor(_ color: CategoryColor?) {
    editor?.color = color
  }

  public func cancelEditor() {
    editor = nil
  }

  /// Checks the name, then writes. A bad name or a failed write keeps the
  /// editor open with a reason and with what the user typed.
  public func saveEditor() {
    guard let editor, !editor.isSaving else { return }
    let editing: ClipCategory.ID? =
      if case .edit(let id) = editor.mode { id } else { nil }
    let name: String
    switch CategoryName.check(editor.name, among: categories, editing: editing) {
    case .failure(let problem):
      self.editor?.problem = .name(problem)
      return
    case .success(let checked):
      name = checked
    }
    let color = editor.color
    let mode = editor.mode
    let pendingClip = editor.pendingClip
    let old = editing.flatMap { id in categories.first { $0.id == id } }
    self.editor?.isSaving = true
    self.editor?.problem = nil
    run { [source] in
      // The editor this save came from; the user may close it and open
      // another while the writes run, and that one is left alone.
      var current = mode
      do {
        switch mode {
        case .create(let clip):
          let made = try await source.createCategory(name: name, color: color)
          if let clip {
            // From here the category exists: if adding the card fails, a
            // second save must only add the card, not make it again.
            if self.editor?.mode == current {
              self.editor?.mode = .edit(made.id)
              self.editor?.pendingClip = clip
            }
            current = .edit(made.id)
            try await source.setMember(true, clipID: clip, categoryID: made.id)
          }
        case .edit(let id):
          if old?.name != name { try await source.renameCategory(id: id, to: name) }
          if old?.color != color { try await source.setCategoryColor(id: id, color) }
          if let pendingClip {
            try await source.setMember(true, clipID: pendingClip, categoryID: id)
          }
        }
        if self.editor?.mode == current { self.editor = nil }
      } catch {
        if self.editor?.mode == current {
          self.editor?.isSaving = false
          self.editor?.problem = .saveFailed
        }
      }
      // The card the category was made from, or added to, changed.
      let clip: Clip.ID? =
        if case .create(let clip) = mode { clip } else { pendingClip }
      self.refresh(changed: Set([clip].compactMap { $0 }))
    }
  }

  /// The first press of Delete: ask before deleting.
  public func askToDelete() {
    guard editor?.canDelete == true else { return }
    editor?.isConfirmingDelete = true
    editor?.problem = nil
  }

  /// The second press: delete. The clips stay in the history.
  public func confirmDelete() {
    guard let editor, editor.isConfirmingDelete, !editor.isSaving,
      case .edit(let id) = editor.mode
    else { return }
    self.editor?.isSaving = true
    run { [source] in
      do {
        try await source.deleteCategory(id: id)
        if self.editor?.mode == .edit(id) { self.editor = nil }
        // `reload` would also send a filter on a missing category back to
        // All; this only saves one load of the deleted category's filter.
        if self.filter == .category(id) { self.filter = .all }
      } catch {
        if self.editor?.mode == .edit(id) {
          self.editor?.isSaving = false
          self.editor?.problem = .deleteFailed
        }
      }
      self.refresh()
    }
  }

  /// Esc: closes the open menu (the card menu, R4a, or a chip's or the
  /// preview's, R4b), else steps back out of the editor (the delete
  /// question first). Returns `false` when there is nothing to close, and
  /// the notch closes instead.
  @discardableResult
  public func escape() -> Bool {
    if cardMenu != nil || controlMenu != nil {
      closeCardMenu()
      closeControlMenu()
      return true
    }
    guard let editor else { return false }
    if editor.isConfirmingDelete {
      self.editor?.isConfirmingDelete = false
    } else {
      self.editor = nil
    }
    return true
  }

  // MARK: - Clips

  public func menu(for id: Clip.ID) -> ShelfCardMenu? {
    guard let card = entries.first(where: { $0.id == id })?.card else { return nil }
    let member = Set(card.categoryIDs)
    return ShelfCardMenu(
      pinTitle: card.isPinned ? "Unpin" : "Pin",
      favouriteTitle: card.isFavourite ? "Remove from Favorites" : "Add to Favorites",
      categories: categories.map {
        ShelfCardMenu.Category(
          id: $0.id, name: $0.name, color: $0.color, isMember: member.contains($0.id))
      }, hostActions: actions(for: id),
      pasteOptions: ShelfCardMenu.PasteOption.offered(for: card.kind), canDelete: canDelete)
  }

  /// Puts the clip in the category, or takes it out when it is in it.
  public func toggle(category: ClipCategory.ID, for id: Clip.ID) {
    guard let card = entries.first(where: { $0.id == id })?.card else { return }
    let member = !card.categoryIDs.contains(category)
    run { [source] in
      try? await source.setMember(member, clipID: id, categoryID: category)
      self.refresh(changed: [id])
    }
  }

  /// Pinned clips are kept forever (DESIGN.md decision 16).
  public func togglePin(_ id: Clip.ID) {
    guard let card = entries.first(where: { $0.id == id })?.card else { return }
    run { [source] in
      try? await source.setPinned(!card.isPinned, clipID: id)
      self.refresh(changed: [id])
    }
  }
}
