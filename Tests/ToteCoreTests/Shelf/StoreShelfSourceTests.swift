import Foundation
import Testing

@testable import ToteCore

/// The shelf read from a seeded store: the extras a card needs (image,
/// file names) and the pass-through calls. The live helper feeds the same
/// source in the wiring slice (W1).
@Suite struct StoreShelfSourceTests {
  let clock = ManualClock()
  let blobs = FakeBlobStore()
  let store: ClipStore
  let source: StoreShelfSource

  init() throws {
    store = try StoreFixtures.inMemoryStore(clock: clock, blobs: blobs)
    source = StoreShelfSource(store: store)
  }

  @discardableResult
  private func add(_ clip: NewClip) throws -> Clip.ID {
    clock.advance(seconds: 1)
    return try store.insert(clip).clip.id
  }

  private static func fileClip(_ names: [String]) -> NewClip {
    NewClip(
      items: names.map { name in
        [
          .init(
            type: PasteboardType("public.file-url"),
            data: Data(URL(fileURLWithPath: "/Users/ana/\(name)").absoluteString.utf8))
        ]
      },
      kind: .file, text: nil, sourceApp: "com.apple.finder", sourceAppName: "Finder")
  }

  @Test func aPageListsClipsNewestFirstWithTheNextCursor() async throws {
    let first = try add(StoreFixtures.text("one"))
    let second = try add(StoreFixtures.text("two"))
    let third = try add(StoreFixtures.text("three"))

    let page = try await source.page(SearchQuery(), limit: 2, after: nil)
    #expect(page.items.map(\.clip.id) == [third, second])
    let rest = try await source.page(SearchQuery(), limit: 2, after: page.next)
    #expect(rest.items.map(\.clip.id) == [first])
    #expect(rest.next == nil)
  }

  @Test func aSmallImageComesInlineAndALargeOneAsItsBlobFile() async throws {
    let small = try add(StoreFixtures.image(bytes: 100, seed: 1))
    let large = try add(StoreFixtures.image(bytes: ClipStore.inlineLimit + 1, seed: 2))

    let items = try await source.page(SearchQuery(), limit: 9, after: nil).items
    let byID = Dictionary(uniqueKeysWithValues: items.map { ($0.clip.id, $0) })

    let smallBytes = Data((0..<100).map { UInt8(truncatingIfNeeded: $0) &+ 1 })
    #expect(byID[small]?.image == .data(smallBytes))
    let hash = try #require(blobs.hashes.first)
    #expect(byID[large]?.image == .file(blobs.url(for: hash)))
  }

  @Test func theImageIsTheFirstImageTypeNotTheFirstType() async throws {
    let png = Data([1, 2, 3])
    let id = try add(
      NewClip(
        items: [
          [
            .init(type: PasteboardType("public.utf8-plain-text"), data: Data("caption".utf8)),
            .init(type: PasteboardType("public.png"), data: png),
          ]
        ], kind: .image, text: "caption", sourceApp: nil))

    let item = try #require(try await source.page(SearchQuery(), limit: 1, after: nil).items.first)
    #expect(item.clip.id == id)
    #expect(item.image == .data(png))
  }

  @Test func aFileClipGivesItsFirstNamesAndItsCount() async throws {
    try add(Self.fileClip(["Report Final.pdf", "b.png", "c.txt", "d.txt", "e.txt"]))

    let item = try #require(try await source.page(SearchQuery(), limit: 1, after: nil).items.first)
    #expect(item.fileNames == ["Report Final.pdf", "b.png", "c.txt"])
    #expect(item.fileCount == 5)
    #expect(item.image == nil)
  }

  @Test func textClipsGetNoExtras() async throws {
    try add(StoreFixtures.text("hello"))
    let item = try #require(try await source.page(SearchQuery(), limit: 1, after: nil).items.first)
    #expect(item == ShelfItem(clip: item.clip))
  }

  @Test func newestIsTheWholeHistoryNotTheSearch() async throws {
    let ids = try (0..<12).map { try add(StoreFixtures.text("clip \($0)")) }
    #expect(try await source.newest(limit: 10) == Array(ids.reversed().prefix(10)))
  }

  @Test func categoriesAndFavouritesGoToTheStore() async throws {
    let id = try add(StoreFixtures.text("star me"))
    let category = try store.createCategory(name: "Colors")

    #expect(try await source.categories() == [category])
    try await source.setFavourite(true, clipID: id)
    #expect(try store.clip(id: id)?.isFavourite == true)
    try await source.setFavourite(false, clipID: id)
    #expect(try store.clip(id: id)?.isFavourite == false)
  }

  /// Worst case (AGENTS.md testing rules): a full page of file clips, each
  /// a copy of thousands of files. The card needs three names and a count,
  /// so the source must not read every item of every clip.
  @Test func aPageOfHugeFileCopiesLoadsInBoundedTime() async throws {
    let fileCount = 2_000
    let names = (0..<fileCount).map { "file-\($0).txt" }
    for index in 0..<ShelfModel.pageSize {
      // The same files in another order, so each copy is a new clip.
      try add(Self.fileClip(Array(names[index...] + names[..<index])))
    }

    let page = try await expectWithinBudget(.milliseconds(100)) {
      try await source.page(SearchQuery(), limit: ShelfModel.pageSize, after: nil)
    }
    #expect(page.items.count == ShelfModel.pageSize)
    #expect(page.items.allSatisfy { $0.fileNames.count == 3 && $0.fileCount == fileCount })
  }
}
