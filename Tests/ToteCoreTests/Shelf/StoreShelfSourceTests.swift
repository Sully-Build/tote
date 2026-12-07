import Foundation
import GRDB
import SQLite3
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
    let category = try store.createCategory(name: "Brand")

    #expect(try await source.categories() == [category])
    try await source.setFavourite(true, clipID: id)
    #expect(try store.clip(id: id)?.isFavourite == true)
    try await source.setFavourite(false, clipID: id)
    #expect(try store.clip(id: id)?.isFavourite == false)
  }

  // MARK: R13: tags for the card labels

  @Test func eachItemCarriesItsStoredTags() async throws {
    var trace = StoreFixtures.text("TypeError: x\n    at f (a.js:1:2)")
    trace.tags = [.error, .stackTrace]
    let traced = try add(trace)
    let plain = try add(StoreFixtures.text("plain words"))

    let items = try await source.page(SearchQuery(), limit: 9, after: nil).items
    let byID = Dictionary(uniqueKeysWithValues: items.map { ($0.clip.id, $0) })
    #expect(byID[traced]?.tags == [.error, .stackTrace])
    #expect(byID[plain]?.tags == [])
  }

  /// Tags are read in chunks, like categories: a page bigger than SQLite's
  /// argument limit still loads, and each clip keeps only its own tags.
  @Test func tagsOfManyClipsLoadInChunks() throws {
    var ids: [Clip.ID] = []
    for index in 0..<(ClipStore.categoryChunk + 3) {
      var clip = StoreFixtures.text("line \(index)")
      clip.tags = index.isMultiple(of: 2) ? [.terminalOutput] : []
      ids.append(try add(clip))
    }
    let clips = try ids.map { try #require(try store.clip(id: $0)) }
    let items = try store.shelfItems(for: clips, fileNameLimit: 1)
    for (index, item) in items.enumerated() {
      #expect(item.tags == (index.isMultiple(of: 2) ? [.terminalOutput] : []))
    }
  }

  // MARK: S12: categories, pins

  @Test func eachItemKnowsTheCategoriesItIsIn() async throws {
    let inBoth = try add(StoreFixtures.text("both"))
    let inNone = try add(StoreFixtures.text("none"))
    let first = try store.createCategory(name: "First")
    let second = try store.createCategory(name: "Second")
    try store.add(clipID: inBoth, to: second.id)
    try store.add(clipID: inBoth, to: first.id)

    let items = try await source.page(SearchQuery(), limit: 9, after: nil).items
    let byID = Dictionary(uniqueKeysWithValues: items.map { ($0.clip.id, $0) })

    #expect(byID[inBoth]?.categoryIDs == [first.id, second.id])
    #expect(byID[inNone]?.categoryIDs == [])
  }

  @Test func categoryChangesAndPinsGoToTheStore() async throws {
    let clip = try add(StoreFixtures.text("file me"))

    let made = try await source.createCategory(name: "Made", color: .green)
    #expect(try store.categories() == [made])
    #expect(made.color == .green)

    try await source.renameCategory(id: made.id, to: "Renamed")
    try await source.setCategoryColor(id: made.id, .pink)
    #expect(try store.categories().first?.name == "Renamed")
    #expect(try store.categories().first?.color == .pink)

    try await source.setMember(true, clipID: clip, categoryID: made.id)
    #expect(try store.categoryIDs(of: clip) == [made.id])
    try await source.setMember(false, clipID: clip, categoryID: made.id)
    #expect(try store.categoryIDs(of: clip) == [])

    try await source.setPinned(true, clipID: clip)
    #expect(try store.clip(id: clip)?.isPinned == true)
    try await source.setPinned(false, clipID: clip)
    #expect(try store.clip(id: clip)?.isPinned == false)

    try await source.deleteCategory(id: made.id)
    #expect(try store.categories() == [])
  }

  /// Worst case (review round 1): a refresh reloads every card loaded so
  /// far, and long scrolling loads more ids than SQLite takes as arguments
  /// in one statement. The default limit is 32,766; macOS's SQLite allows
  /// 500,000, so the test sets the default on its connection, as other
  /// SQLite builds have it. The category read goes in chunks, and a clip
  /// on either side of a chunk edge keeps its own categories.
  @Test func moreCardsThanSQLiteTakesArgumentsStillGetTheirCategories() throws {
    let limit = store.database.writeWithoutTransaction { db in
      sqlite3_limit(db.sqliteConnection, SQLITE_LIMIT_VARIABLE_NUMBER, 32_766)
      return sqlite3_limit(db.sqliteConnection, SQLITE_LIMIT_VARIABLE_NUMBER, -1)
    }
    #expect(limit == 32_766)
    let first = try store.createCategory(name: "First")
    let second = try store.createCategory(name: "Second")
    var clips: [Clip] = []
    for index in 0..<(2 * ClipStore.categoryChunk + 10) {
      clock.advance(seconds: 1)
      clips.append(try store.insert(StoreFixtures.text("clip \(index)")).clip)
    }
    let edge = ClipStore.categoryChunk
    for index in [0, edge - 1, edge, 2 * edge, clips.count - 1] {
      try store.add(clipID: clips[index].id, to: second.id)
      try store.add(clipID: clips[index].id, to: first.id)
    }
    // Ids the store does not hold, past the argument limit in total.
    let template = clips[0]
    let missing = (1...40_000).map { offset -> Clip in
      var clip = template
      clip.id = 10_000_000 + Int64(offset)
      return clip
    }

    let items = try expectWithinBudget(.milliseconds(500)) {
      try store.shelfItems(for: clips + missing, fileNameLimit: 3)
    }

    #expect(items.count == clips.count + missing.count)
    for index in [0, edge - 1, edge, 2 * edge, clips.count - 1] {
      #expect(items[index].categoryIDs == [first.id, second.id], "clip \(index)")
    }
    #expect(items[1].categoryIDs.isEmpty)
    #expect(items[edge + 1].categoryIDs.isEmpty)
    #expect(items.suffix(missing.count).allSatisfy { $0.categoryIDs.isEmpty })
  }

  /// Worst case: a full page of clips, each in every one of many
  /// categories. The membership read is one query for the page, and its
  /// cost grows with the links of the page's clips only.
  @Test func aPageOfClipsInManyCategoriesLoadsInBoundedTime() async throws {
    let categories = try (0..<200).map { try store.createCategory(name: "C\($0)") }
    for index in 0..<ShelfModel.pageSize {
      let clip = try add(StoreFixtures.text("clip \(index)"))
      for category in categories { try store.add(clipID: clip, to: category.id) }
    }

    let page = try await expectWithinBudget(.milliseconds(250)) {
      try await source.page(SearchQuery(), limit: ShelfModel.pageSize, after: nil)
    }
    #expect(page.items.allSatisfy { $0.categoryIDs.count == categories.count })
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

    let page = try await expectWithinBudget(.seconds(1)) {
      try await source.page(SearchQuery(), limit: ShelfModel.pageSize, after: nil)
    }
    #expect(page.items.count == ShelfModel.pageSize)
    #expect(page.items.allSatisfy { $0.fileNames.count == 3 && $0.fileCount == fileCount })
  }

  // MARK: read size (S18)

  /// The card reads `ShelfCard.scanLimit` scalars of a clip's text. The
  /// page carries only that much, so a page of huge clips never holds
  /// their whole text in memory, and nothing downstream can read more
  /// (ENV-3 open point 1: a size check, not a time budget).
  @Test func aPageCarriesOnlyThePrefixOfTextThatTheCardReads() async throws {
    // Two- and four-byte scalars, so a cut by bytes or UTF-16 units shows.
    let huge = String(repeating: "é😀b", count: 700_000)
    try add(StoreFixtures.text(huge))
    let image = try add(StoreFixtures.image(bytes: 100))
    try store.setOCRText(huge, clipID: image)

    let items = try await source.page(SearchQuery(), limit: 2, after: nil).items

    let prefix = String(String.UnicodeScalarView(huge.unicodeScalars.prefix(ShelfCard.scanLimit)))
    #expect(items.map(\.clip.kind) == [.image, .text])
    #expect(items[1].clip.text == prefix)
    #expect(items[0].clip.ocrText == prefix)
    // The prefix is all the card needs: the same card as from the full text.
    var fullClip = items[1].clip
    fullClip.text = huge
    let full = ShelfItem(clip: fullClip)
    #expect(
      ShelfCard(items[1], now: clock.now, slot: nil) == ShelfCard(full, now: clock.now, slot: nil))
  }

  @Test func aPageOfShortTextsIsUncut() async throws {
    try add(StoreFixtures.text("short"))
    let item = try #require(try await source.page(SearchQuery(), limit: 1, after: nil).items.first)
    #expect(item.clip.text == "short")
  }

  /// S10 review finding 2: a copy of 100,000 files has 100,000 rows. The
  /// card counts to one past the cap ("10,000+ files"), not every row.
  @Test func aFileCopyOverTheCapCountsToOnePastTheCap() throws {
    let clip = try #require(
      try store.clip(id: add(Self.fileClip((0..<9).map { "f\($0).txt" }))))

    let capped = try store.shelfItems(for: [clip], fileNameLimit: 3, fileCountCap: 5)
    let uncapped = try store.shelfItems(for: [clip], fileNameLimit: 3, fileCountCap: 9)

    #expect(capped.first?.fileCount == 6)
    #expect(uncapped.first?.fileCount == 9)
    #expect(ShelfCard.fileCountCap == PreviewLimits.fileCountCap)
  }

  /// The names and the count of a file card cost the same for a copy of
  /// 200 files as for 400 when the cap is 50: neither read walks every row.
  /// Counted in SQLite steps, so machine load cannot hide a full walk
  /// (ENV-3 open point 1, R4).
  @Test func aFileCardsReadDoesNotGrowWithTheNumberOfFiles() throws {
    let cap = 50
    let small = try #require(
      try store.clip(id: add(Self.fileClip((0..<(4 * cap)).map { "s\($0).txt" }))))
    let big = try #require(
      try store.clip(id: add(Self.fileClip((0..<(8 * cap)).map { "b\($0).txt" }))))
    let meter = StoreWorkMeter(store)

    let smallRead = try meter.work {
      try store.shelfItems(for: [small], fileNameLimit: 3, fileCountCap: cap)
    }
    let bigRead = try meter.work {
      try store.shelfItems(for: [big], fileNameLimit: 3, fileCountCap: cap)
    }

    #expect(smallRead.value.first?.fileNames.count == 3)
    #expect(bigRead.value.first?.fileCount == cap + 1)
    #expect(smallRead.steps > 0)
    #expect(
      bigRead.steps <= smallRead.steps + smallRead.steps / 4,
      "\(bigRead.steps) steps for 400 files, \(smallRead.steps) for 200")
  }
}
