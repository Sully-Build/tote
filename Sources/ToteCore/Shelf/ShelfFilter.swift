/// Where macOS's own screenshot tool puts a screenshot on the clipboard.
/// An image clip from one of these apps is a screenshot.
///
/// S14 adds screenshots from the screenshot folder; it must store them with
/// one of these source apps, or add its own here, or the screenshots chip
/// will not show them.
public enum ScreenshotSource {
  public static let bundleIDs: Set<String> = [
    "com.apple.screencaptureui",
    "com.apple.screenshot.launcher",
  ]
}

/// What the chip row shows (DESIGN.md section 3, row 2). One chip filter is
/// on at a time; the search text narrows it further.
public enum ShelfFilter: Sendable, Hashable {
  case all
  case favourites
  case screenshots
  /// Picked in the types chip's menu.
  case kind(ClipKind)
  case category(ClipCategory.ID)

  /// The store query for this chip and the search box text, or `nil` when
  /// the two cannot both hold (the types chip says links, the text says
  /// `@image`), so the shelf shows "no results" without asking the store.
  public func query(searchText: String) -> SearchQuery? {
    var query = SearchQuery.parse(searchText)
    switch self {
    case .all:
      break
    case .favourites:
      query.favouritesOnly = true
    case .screenshots:
      if !query.kinds.isEmpty, !query.kinds.contains(.image) { return nil }
      query.screenshotsOnly = true
    case .kind(let kind):
      if !query.kinds.isEmpty, !query.kinds.contains(kind) { return nil }
      query.kinds = [kind]
    case .category(let id):
      query.category = id
    }
    return query
  }
}

/// One chip in the row, in this order: favourites, types, screenshots,
/// All, the user's categories, then "+" (DESIGN.md section 3).
public enum ShelfChip: Sendable, Hashable, Identifiable {
  case favourites
  /// Opens a menu of clip kinds.
  case types
  case screenshots
  case all
  case category(id: ClipCategory.ID, name: String)
  /// New category. S12 owns creating categories.
  case newCategory

  public var id: Self { self }

  public static func row(categories: [ClipCategory]) -> [ShelfChip] {
    let sorted = categories.sorted { ($0.position, $0.id) < ($1.position, $1.id) }
    return [.favourites, .types, .screenshots, .all]
      + sorted.map { .category(id: $0.id, name: $0.name) } + [.newCategory]
  }

  public func isSelected(by filter: ShelfFilter) -> Bool {
    switch (self, filter) {
    case (.favourites, .favourites), (.screenshots, .screenshots), (.all, .all),
      (.types, .kind):
      true
    case (.category(let id, _), .category(let selected)):
      id == selected
    default:
      false
    }
  }

  /// The filter after a click on this chip, or `nil` when the click does
  /// not change the filter (the types menu, "+"). Clicking the selected
  /// chip again turns it off, back to All.
  public func filter(afterTapWhen current: ShelfFilter) -> ShelfFilter? {
    let picked: ShelfFilter
    switch self {
    case .favourites: picked = .favourites
    case .screenshots: picked = .screenshots
    case .all: picked = .all
    case .category(let id, _): picked = .category(id)
    case .types, .newCategory: return nil
    }
    return picked == current ? .all : picked
  }
}

extension ClipKind {
  /// The kind's name in the types chip's menu.
  public var menuTitle: String {
    switch self {
    case .text: "Text"
    case .link: "Links"
    case .image: "Images"
    case .file: "Files"
    case .color: "Colors"
    case .code: "Code"
    case .json: "JSON"
    }
  }
}
