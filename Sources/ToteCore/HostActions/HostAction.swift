import Foundation

/// A command the host adds to clips in the notch, for example "Send to
/// chat" (DESIGN.md section 5). The host lists them in
/// `startTote({ actions })`; the client sends them with `actions.set`.
///
/// Picking one sends `event.action` with the clip, and nothing else ever
/// sends a clip to the host: DESIGN.md decision 5 lets the host see a clip
/// only when the user sends it.
public struct ShelfHostAction: Sendable, Hashable, Identifiable {
  /// The action that also runs from the quick note button in the shelf's
  /// top row (DESIGN.md decision 17). DESIGN.md section 5 gives Sully's
  /// action this id. A host without it gets no quick note button, because
  /// the button has nothing to call.
  public static let quickNoteID = "quick-note"

  public let id: String
  public let label: String
  /// `nil` shows the action on every kind (`any`).
  public let kinds: Set<ClipKind>?

  public init(id: String, label: String, kinds: Set<ClipKind>?) {
    self.id = id
    self.label = label
    self.kinds = kinds
  }

  public init(_ action: ToteProtocol.HostAction) {
    let kinds = action.types.map { ClipKind(hostActionType: $0) }
    self.init(
      id: action.id, label: action.label,
      kinds: kinds.contains(nil) ? nil : Set(kinds.compactMap { $0 }))
  }

  public func applies(to kind: ClipKind) -> Bool {
    kinds?.contains(kind) ?? true
  }

  /// The host's list, in the host's order.
  public static func list(_ actions: [ToteProtocol.HostAction]) -> [ShelfHostAction] {
    actions.map(ShelfHostAction.init)
  }
}

extension [ShelfHostAction] {
  /// The actions that show on a clip of `kind`, in the host's order.
  public func `for`(_ kind: ClipKind) -> [ShelfHostAction] {
    filter { $0.applies(to: kind) }
  }

  public var quickNote: ShelfHostAction? {
    first { $0.id == ShelfHostAction.quickNoteID }
  }
}

extension ClipKind {
  /// `nil` for `any`. Raw values match, as with `ToteProtocol.ClipKind`.
  init?(hostActionType: ToteProtocol.HostActionType) {
    self.init(rawValue: hostActionType.rawValue)
  }
}

/// The rules the schema states in words for `actions.set`. The helper
/// refuses a list that breaks one whole, as it does bad settings: an empty
/// id cannot be told apart in `event.action`, two actions with one id would
/// send the host the wrong one, and a blank label is a button with no name.
public enum HostActionCheck {
  /// A menu with more than this many entries on every card is not a menu
  /// any more; the limit also bounds the work done per card.
  public static let maxCount = 12
  /// Characters (what the user sees as letters). A longer label makes the
  /// card menu wider than a small screen.
  public static let maxLabelLength = 40
  /// Ids come back in every `event.action`; a long one is a host bug.
  public static let maxIDLength = 100

  /// The first problem, as `$.path: rule`, or `nil` when the list is fine.
  /// Never holds an id or label (the same form as `SettingsCheck`).
  public static func problem(in actions: [ToteProtocol.HostAction]) -> String? {
    if actions.count > maxCount { return "$.actions: at most \(maxCount) actions" }
    var ids: Set<String> = []
    for (index, action) in actions.enumerated() {
      if action.id.isEmpty { return "$.actions[\(index)].id: must not be empty" }
      if action.id.count > maxIDLength {
        return "$.actions[\(index)].id: at most \(maxIDLength) characters"
      }
      if action.label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
        return "$.actions[\(index)].label: must have text"
      }
      if action.label.count > maxLabelLength {
        return "$.actions[\(index)].label: at most \(maxLabelLength) characters"
      }
      if !ids.insert(action.id).inserted {
        return "$.actions[\(index)].id: used by an earlier action"
      }
    }
    return nil
  }
}
