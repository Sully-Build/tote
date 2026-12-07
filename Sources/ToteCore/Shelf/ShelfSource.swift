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
  /// Ids of the newest clips of the whole history, for the `^⌘N` badges.
  func newest(limit: Int) async throws -> [Clip.ID]
  func categories() async throws -> [ClipCategory]
  func setFavourite(_ favourite: Bool, clipID: Clip.ID) async throws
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
    let page = try store.search(query, limit: limit, after: cursor)
    let items = try store.shelfItems(for: page.clips, fileNameLimit: Self.fileNameLimit)
    return ShelfPage(items: items, next: page.next)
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
}
