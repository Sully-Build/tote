/// One page of the shelf row, newest first.
public struct ShelfPage: Sendable, Equatable {
  public var items: [ShelfItem]
  /// Where the next page starts; `nil` at the end of the history.
  public var next: SearchCursor?

  public init(items: [ShelfItem], next: SearchCursor?) {
    self.items = items
    self.next = next
  }
}

/// Where the shelf reads clips from and writes the favourite star to.
///
/// The seam between the shelf and the rest of the helper: `ShelfModel`
/// only talks to this, so tests drive it with a fake and the demo with a
/// seeded store. The live helper (wiring slice W1) passes a
/// `StoreShelfSource` over the real store, and also calls
/// `ShelfModel.refresh()` when capture stores a new clip.
public protocol ShelfSource: Sendable {
  func page(_ query: SearchQuery, limit: Int, after cursor: SearchCursor?) async throws
    -> ShelfPage
  /// R14d: the ids of the clips that match `query`, newest first, from just
  /// after `cursor` down to and including the clip at `end` (to the end of
  /// the history when `nil`). Ids only, no text and no card extras: a
  /// refresh checks the cards the user scrolled to with this, so a copy
  /// while 10,000 cards are loaded reads one page of clips, not 10,000.
  func ids(_ query: SearchQuery, after cursor: SearchCursor, through end: SearchCursor?)
    async throws -> [Clip.ID]
  /// R14d: the items of these clips, read as `page` reads them (the text
  /// prefix the card reads, the card extras). A clip that is gone is left
  /// out; the order is not kept.
  func items(_ ids: [Clip.ID]) async throws -> [ShelfItem]
  /// Ids of the newest clips of the whole history, for the `^⌘N` badges.
  func newest(limit: Int) async throws -> [Clip.ID]
  func categories() async throws -> [ClipCategory]
  func setFavourite(_ favourite: Bool, clipID: Clip.ID) async throws

  // S12: pins and categories.
  func setPinned(_ pinned: Bool, clipID: Clip.ID) async throws
  func createCategory(name: String, color: CategoryColor?) async throws -> ClipCategory
  func renameCategory(id: ClipCategory.ID, to name: String) async throws
  func setCategoryColor(id: ClipCategory.ID, _ color: CategoryColor?) async throws
  func deleteCategory(id: ClipCategory.ID) async throws
  /// Puts the clip in the category (`true`) or takes it out.
  func setMember(_ member: Bool, clipID: Clip.ID, categoryID: ClipCategory.ID) async throws
}

/// The shelf over a `ClipStore`. Calls run off the main actor (the store's
/// reads block), so typing in the search field never waits on SQLite.
public struct StoreShelfSource: ShelfSource {
  public let store: ClipStore
  /// A file card names at most this many files.
  public static let fileNameLimit = 3

  public init(store: ClipStore) {
    self.store = store
  }

  @concurrent
  public func page(_ query: SearchQuery, limit: Int, after cursor: SearchCursor?) async throws
    -> ShelfPage
  {
    // The card reads no more of the text than this (ENV-3 open point 1).
    let page = try store.search(
      query, limit: limit, after: cursor, textPrefix: ShelfCard.scanLimit)
    let items = try store.shelfItems(for: page.clips, fileNameLimit: Self.fileNameLimit)
    return ShelfPage(items: items, next: page.next)
  }

  @concurrent
  public func ids(_ query: SearchQuery, after cursor: SearchCursor, through end: SearchCursor?)
    async throws -> [Clip.ID]
  {
    try store.searchIDs(query, after: cursor, through: end)
  }

  @concurrent
  public func items(_ ids: [Clip.ID]) async throws -> [ShelfItem] {
    let clips = try store.clips(ids: ids, textPrefix: ShelfCard.scanLimit)
    return try store.shelfItems(for: clips, fileNameLimit: Self.fileNameLimit)
  }

  @concurrent
  public func newest(limit: Int) async throws -> [Clip.ID] {
    try store.recentClips(limit: limit).map(\.id)
  }

  @concurrent
  public func categories() async throws -> [ClipCategory] {
    try store.categories()
  }

  @concurrent
  public func setFavourite(_ favourite: Bool, clipID: Clip.ID) async throws {
    try store.setFavourite(favourite, clipID: clipID)
  }

  @concurrent
  public func setPinned(_ pinned: Bool, clipID: Clip.ID) async throws {
    try store.setPinned(pinned, clipID: clipID)
  }

  @concurrent
  public func createCategory(name: String, color: CategoryColor?) async throws -> ClipCategory {
    try store.createCategory(name: name, color: color)
  }

  @concurrent
  public func renameCategory(id: ClipCategory.ID, to name: String) async throws {
    try store.renameCategory(id: id, to: name)
  }

  @concurrent
  public func setCategoryColor(id: ClipCategory.ID, _ color: CategoryColor?) async throws {
    try store.setCategoryColor(id: id, color)
  }

  @concurrent
  public func deleteCategory(id: ClipCategory.ID) async throws {
    try store.deleteCategory(id: id)
  }

  @concurrent
  public func setMember(_ member: Bool, clipID: Clip.ID, categoryID: ClipCategory.ID)
    async throws
  {
    if member {
      try store.add(clipID: clipID, to: categoryID)
    } else {
      try store.remove(clipID: clipID, from: categoryID)
    }
  }
}
