import Foundation

/// Why a category name cannot be used.
public enum CategoryNameProblem: Error, Sendable, Hashable {
  case empty
  case tooLong
  /// Another category already has this name (case does not count).
  case taken

  /// Shown under the name field.
  public var message: String {
    switch self {
    case .empty: "Type a name."
    case .tooLong: "Use \(CategoryName.maxLength) characters or fewer."
    case .taken: "You already have a category with this name."
    }
  }
}

/// What a category may be called (S12).
///
/// A name is one chip label: one line, no blank ends, short enough to read
/// at a glance, and different from every other category, or two chips
/// would look the same and filter different clips.
public enum CategoryName {
  /// In characters as a person sees them (an emoji is one).
  public static let maxLength = 32
  /// Unicode scalars a name may hold. 32 characters, even emoji made of
  /// several scalars each, stay below it; one letter piled with hundreds of
  /// combining marks does not.
  static let scalarLimit = 320
  /// Unicode scalars the check reads, white space included, before it gives
  /// up with `.tooLong`. A pasted 8 MB text (even 8 MB of blank lines before
  /// a short word) is never read, copied or segmented in full.
  static let inputLimit = 4_096

  /// The cleaned name, or why it cannot be used. `editing` is the category
  /// being renamed: its own name is not "taken".
  ///
  /// Runs of white space (newlines and tabs too) become one space and the
  /// ends are trimmed. Reads at most `inputLimit` scalars of the input.
  public static func check(
    _ raw: String, among categories: [ClipCategory], editing: ClipCategory.ID?
  ) -> Result<String, CategoryNameProblem> {
    var scalars = String.UnicodeScalarView()
    var pendingSpace = false
    var read = 0
    for scalar in raw.unicodeScalars {
      read += 1
      if read > inputLimit { return .failure(.tooLong) }
      if scalar.properties.isWhitespace {
        pendingSpace = !scalars.isEmpty
        continue
      }
      if pendingSpace {
        scalars.append(" ")
        pendingSpace = false
      }
      scalars.append(scalar)
      if scalars.count > scalarLimit { return .failure(.tooLong) }
    }
    let name = String(scalars)
    if name.isEmpty { return .failure(.empty) }
    if name.count > maxLength { return .failure(.tooLong) }
    let taken = categories.contains { category in
      category.id != editing && category.name.caseInsensitiveCompare(name) == .orderedSame
    }
    return taken ? .failure(.taken) : .success(name)
  }
}

/// Something went wrong in the category editor.
public enum CategoryEditorProblem: Sendable, Hashable {
  case name(CategoryNameProblem)
  /// The store did not take the change. The editor stays open with what
  /// the user typed, so nothing is lost.
  case saveFailed
  case deleteFailed

  public var message: String {
    switch self {
    case .name(let problem): problem.message
    case .saveFailed: "Could not save. Try again."
    case .deleteFailed: "Could not delete. Try again."
    }
  }
}

/// The small editor that makes, renames, recolours and deletes a category
/// (S12). It shows inside the open notch, never as a separate window, so
/// the app in front keeps focus (AGENTS.md rule 5).
public struct CategoryEditor: Sendable, Equatable {
  public enum Mode: Sendable, Equatable {
    /// "+" chip, or "New category…" on a card, which then goes in it.
    case create(adding: Clip.ID?)
    case edit(ClipCategory.ID)
  }

  public var mode: Mode
  public var name: String
  public var color: CategoryColor?
  public var problem: CategoryEditorProblem?
  /// The delete button was pressed once; a second press deletes.
  public var isConfirmingDelete = false
  /// A write is in flight: the buttons wait.
  public var isSaving = false
  /// A card still to put in this category: "New category…" on a card made
  /// the category but could not add the card. The next save adds it.
  public var pendingClip: Clip.ID?

  public init(mode: Mode, name: String = "", color: CategoryColor? = nil) {
    self.mode = mode
    self.name = name
    self.color = color
  }

  public var title: String {
    switch mode {
    case .create: "New category"
    case .edit: "Edit category"
    }
  }

  /// Only an existing category can be deleted.
  public var canDelete: Bool {
    if case .edit = mode { true } else { false }
  }
}
