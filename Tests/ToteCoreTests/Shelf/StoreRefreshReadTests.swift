import Foundation
import Testing

@testable import ToteCore

/// R14d over a real store: the id check a refresh makes below the first
/// page (`ShelfSource.ids`), the read of the few clips it is missing
/// (`ShelfSource.items`), and the proof that a copy while 10,000 cards are
/// loaded reads one page of clips. Counts, not time.
@Suite struct StoreRefreshReadTests {
  let clock = ManualClock()
  let store: ClipStore
  let source: StoreShelfSource

  init() throws {
    store = try StoreFixtures.inMemoryStore(clock: clock)
    source = StoreShelfSource(store: store)
  }

  @discardableResult
  private func add(_ text: String, advance: Bool = true) throws -> Clip.ID {
    if advance { clock.advance(seconds: 1) }
    return try store.insert(StoreFixtures.text(text)).clip.id
  }

  private func cursor(_ id: Clip.ID) throws -> SearchCursor {
    SearchCursor(after: try #require(try store.clip(id: id)))
  }

  /// Ids from just after one clip down to and including another, newest
  /// first, as paging would list them; two clips copied in the same
  /// second keep the id order.
  @Test(
    arguments: [
      // (after, through, expected); clips 1...8, 4 and 5 copied together.
      (8, 1, [7, 6, 5, 4, 3, 2, 1]),
      (8, 5, [7, 6, 5]),
      (5, 4, [4]),
      (6, 4, [5, 4]),
      (7, 7, []),
      (3, nil, [2, 1]),
      (1, nil, []),
    ] as [(Int, Int?, [Int])])
  func idsListTheMatchesBetweenTwoClips(after: Int, through: Int?, expected: [Int]) throws {
    for index in 1...8 { try add("clip \(index)", advance: index != 5) }
    let ids = try store.searchIDs(
      SearchQuery(), after: cursor(Clip.ID(after)), through: through.map { try cursor(Clip.ID($0)) }
    )
    #expect(ids == expected.map { Clip.ID($0) })
  }

  /// The id check matches exactly what a page of the same query matches.
  @Test func idsFollowTheQueryAsAPageDoes() async throws {
    for index in 1...30 { try add(index % 3 == 0 ? "alpha \(index)" : "beta \(index)") }
    let query = SearchQuery(terms: ["alpha"])
    let first = try await source.page(query, limit: 3, after: nil)
    let rest = try await source.page(query, limit: 100, after: first.next)
    let ids = try await source.ids(query, after: try #require(first.next), through: nil)
    #expect(ids == rest.items.map(\.clip.id))
    #expect(ids.count == 7)
  }

  /// The clips a refresh is missing come with the card's text prefix and
  /// extras; a clip that is gone is left out; more ids than one SQLite
  /// statement takes still all come back.
  @Test func itemsReadTheGivenClipsAsAPageDoes() async throws {
    let huge = try add(String(repeating: "é😀b", count: 2_000))
    let ids = try (1...1_200).map { try add("short \($0)") }
    let items = try await source.items([huge, 999_999] + ids)
    #expect(items.count == 1 + ids.count)
    let big = try #require(items.first { $0.clip.id == huge })
    #expect(big.clip.text?.unicodeScalars.count == ShelfCard.scanLimit)
    let page = try await source.page(SearchQuery(), limit: 2_000, after: nil)
    #expect(Set(items.map(\.clip.id)) == Set(page.items.map(\.clip.id)))
    #expect(big == page.items.first { $0.clip.id == huge })
  }

  /// The user's case over the real store: 10,000 cards loaded, then a copy.
  /// The refresh reads one page of clips (60 rows with text) and only ids
  /// for the rest; every card further down stays as it was built.
  @MainActor @Test func aCopyWithTenThousandCardsLoadedReadsOnlyOnePageFromTheStore() async throws {
    for index in 1...10_000 { try add("clip \(index)") }
    let counting = CountingSource(source)
    // The shelf's clock stands still, so no card's age changes on its own.
    let now = clock.now.addingTimeInterval(60)
    let model = ShelfModel(source: counting, now: { now })
    model.opened()
    await model.settle()
    while model.next != nil {
      model.cardAppeared(model.cards[model.cards.count - 1].id)
      await model.settle()
    }
    #expect(model.cards.count == 10_000)
    let before = model.entries
    let rows = counting.rows

    try add("a new copy")
    model.refresh()
    await model.settle()

    #expect(counting.rows - rows == ShelfModel.pageSize)
    #expect(counting.ids == 10_000 - ShelfModel.pageSize + 1)
    #expect(model.cards.count == 10_001)
    #expect(
      Array(model.entries.dropFirst(ShelfModel.pageSize + 1))
        == Array(before.dropFirst(ShelfModel.pageSize)))
  }
}

/// Counts the clips a source hands out with their text, and the ids it
/// hands out alone.
private final class CountingSource: ShelfSource, @unchecked Sendable {
  let base: any ShelfSource
  private let lock = NSLock()
  private var rowCount = 0
  private var idCount = 0
  var rows: Int { lock.withLock { rowCount } }
  var ids: Int { lock.withLock { idCount } }

  init(_ base: any ShelfSource) { self.base = base }

  func page(_ query: SearchQuery, limit: Int, after cursor: SearchCursor?) async throws
    -> ShelfPage
  {
    let page = try await base.page(query, limit: limit, after: cursor)
    lock.withLock { rowCount += page.items.count }
    return page
  }
  func ids(_ query: SearchQuery, after cursor: SearchCursor, through end: SearchCursor?)
    async throws -> [Clip.ID]
  {
    let ids = try await base.ids(query, after: cursor, through: end)
    lock.withLock { idCount += ids.count }
    return ids
  }
  func items(_ ids: [Clip.ID]) async throws -> [ShelfItem] {
    let items = try await base.items(ids)
    lock.withLock { rowCount += items.count }
    return items
  }
  func newest(limit: Int) async throws -> [Clip.ID] { try await base.newest(limit: limit) }
  func categories() async throws -> [ClipCategory] { try await base.categories() }
  func setFavourite(_ favourite: Bool, clipID: Clip.ID) async throws {}
  func setPinned(_ pinned: Bool, clipID: Clip.ID) async throws {}
  func createCategory(name: String, color: CategoryColor?) async throws -> ClipCategory {
    try await base.createCategory(name: name, color: color)
  }
  func renameCategory(id: ClipCategory.ID, to name: String) async throws {}
  func setCategoryColor(id: ClipCategory.ID, _ color: CategoryColor?) async throws {}
  func deleteCategory(id: ClipCategory.ID) async throws {}
  func setMember(_ member: Bool, clipID: Clip.ID, categoryID: ClipCategory.ID) async throws {}
}
