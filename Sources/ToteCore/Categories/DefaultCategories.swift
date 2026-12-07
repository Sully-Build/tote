import Foundation

/// A category the host offers as a default (R5): Sully, for example, can
/// start the user with categories that fit Sully. Once added it is a normal
/// category; the host never changes or removes it after that.
public struct HostDefaultCategory: Sendable, Equatable {
  /// Chosen by the host and stable across its releases. Tote records the
  /// ids it has seen, so a default is added once, never again.
  public var id: String
  public var name: String
  public var color: CategoryColor

  public init(id: String, name: String, color: CategoryColor) {
    self.id = id
    self.name = name
    self.color = color
  }

  public init(_ wire: ToteProtocol.DefaultCategory) {
    self.init(id: wire.id, name: wire.name, color: CategoryColor(wire.color))
  }
}

extension CategoryColor {
  /// The wire colour. A switch, not the raw value, so a colour added to
  /// the schema without one here fails to compile instead of failing at
  /// run time.
  public init(_ wire: ToteProtocol.CategoryColor) {
    switch wire {
    case .red: self = .red
    case .orange: self = .orange
    case .yellow: self = .yellow
    case .green: self = .green
    case .teal: self = .teal
    case .blue: self = .blue
    case .purple: self = .purple
    case .pink: self = .pink
    }
  }
}

/// Checks the limits that the schema states in words but the decoder does
/// not enforce (the colour it does). The helper refuses a bad list whole,
/// before anything is added or recorded: half a list taken would record
/// ids the host did not mean to send.
public enum DefaultCategoryCheck {
  /// More would crowd the chip row before the user made one category; the
  /// same limit as host actions.
  public static let maxCount = 12
  /// Characters. An id is a host's constant; a long one is a host bug.
  public static let maxIDLength = 100

  /// The first problem, as `$.path: rule`, or `nil` when the list is fine.
  /// Never holds an id or name (the same form as `SettingsCheck`).
  ///
  /// Names follow the rules of a name the user types (`CategoryName`):
  /// cleaned the same way, at most 32 characters, and no two the same
  /// with case aside, or two chips would look alike.
  public static func problem(in categories: [ToteProtocol.DefaultCategory]) -> String? {
    if categories.count > maxCount { return "$.categories: at most \(maxCount) defaults" }
    var ids: Set<String> = []
    var names: [ClipCategory] = []
    for (index, category) in categories.enumerated() {
      let path = "$.categories[\(index)]"
      if category.id.isEmpty { return "\(path).id: must not be empty" }
      if category.id.count > maxIDLength { return "\(path).id: at most \(maxIDLength) characters" }
      if !ids.insert(category.id).inserted { return "\(path).id: used by an earlier default" }
      switch CategoryName.check(category.name, among: names, editing: nil) {
      case .success(let name):
        names.append(ClipCategory(id: Int64(index), name: name, position: index))
      case .failure(.empty): return "\(path).name: must have text"
      case .failure(.tooLong):
        return "\(path).name: at most \(CategoryName.maxLength) characters"
      case .failure(.taken): return "\(path).name: used by an earlier default"
      }
    }
    return nil
  }
}

/// What Tote does with each default the host sends (R5, user decisions 2
/// to 4). Pure, so every case is a table test; `ClipStore` runs it inside
/// one write, so the record and the categories never disagree.
public enum DefaultCategoryPlan {
  public enum Step: Sendable, Equatable {
    /// Add the category (its name cleaned) after the others and record
    /// its id.
    case add(HostDefaultCategory)
    /// Record the id only: a category with this name exists already.
    case record(String)
  }

  /// The steps for `defaults`, in list order.
  ///
  /// An id in `seen` gets no step, whatever happened to its category: the
  /// user's rename, recolour or delete always wins, and a host that
  /// changes a default's name or colour in a later release does not touch
  /// the user's copy. A name that `CategoryName` refuses gets no step
  /// either (`DefaultCategoryCheck` refuses such a list first), so a host
  /// that fixes the name later still gets its default added.
  public static func steps(
    for defaults: [HostDefaultCategory], seen: Set<String>, existing: [ClipCategory]
  ) -> [Step] {
    var seen = seen
    var categories = existing
    var steps: [Step] = []
    for entry in defaults where !seen.contains(entry.id) {
      switch CategoryName.check(entry.name, among: categories, editing: nil) {
      case .success(let name):
        seen.insert(entry.id)
        steps.append(.add(HostDefaultCategory(id: entry.id, name: name, color: entry.color)))
        categories.append(ClipCategory(id: -1, name: name, position: Int.max, color: entry.color))
      case .failure(.taken):
        seen.insert(entry.id)
        steps.append(.record(entry.id))
      case .failure(.empty), .failure(.tooLong):
        continue
      }
    }
    return steps
  }
}
