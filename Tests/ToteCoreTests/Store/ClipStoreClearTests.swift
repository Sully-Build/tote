import Foundation
import Testing

@testable import ToteCore

/// Clear history (DESIGN.md decision 24, audit finding 1). Keeps what the
/// user marked (questions.md Q6 ruling: pinned and favourite clips) and the
/// categories; deletes every other clip with its stored data.
@Suite struct ClipStoreClearTests {
  let clock = ManualClock()
  let blobs = FakeBlobStore()

  struct Row: Sendable, CustomTestStringConvertible {
    let pinned: Bool
    let favourite: Bool
    let kept: Bool
    var testDescription: String { "pinned \(pinned), favourite \(favourite)" }
  }

  @Test(arguments: [
    Row(pinned: false, favourite: false, kept: false),
    Row(pinned: true, favourite: false, kept: true),
    Row(pinned: false, favourite: true, kept: true),
    Row(pinned: true, favourite: true, kept: true),
  ])
  func clearingKeepsOnlyPinnedAndFavouriteClips(row: Row) throws {
    let store = try StoreFixtures.inMemoryStore(clock: clock, blobs: blobs)
    let id = try store.insert(StoreFixtures.text("a clip")).clip.id
    try store.setPinned(row.pinned, clipID: id)
    try store.setFavourite(row.favourite, clipID: id)

    let deleted = try store.clearHistory()

    #expect(deleted == (row.kept ? 0 : 1))
    #expect((try store.clip(id: id) != nil) == row.kept)
  }

  /// Unlike the sweep, the age of a clip does not matter: a clip copied a
  /// second ago goes too.
  @Test func clearingDeletesNewClipsAndCountsThem() throws {
    let store = try StoreFixtures.inMemoryStore(clock: clock, blobs: blobs)
    for n in 1...5 { try store.insert(StoreFixtures.text("clip \(n)")) }

    #expect(try store.clearHistory() == 5)
    #expect(try store.clipCount() == 0)
    #expect(try store.clearHistory() == 0)
  }

  @Test func clearingRemovesBlobsOnlyDeletedClipsUsedAndKeepsCategories() throws {
    let store = try StoreFixtures.inMemoryStore(clock: clock, blobs: blobs)
    let shared = StoreFixtures.image(bytes: 50_000).items[0][0]
    let gone = try store.insert(StoreFixtures.image(bytes: 60_000, seed: 3)).clip.id
    try store.insert(NewClip(items: [[shared]], kind: .image, text: nil, sourceApp: nil))
    let kept = try store.insert(
      NewClip(
        items: [
          [shared, .init(type: PasteboardType("public.utf8-plain-text"), data: Data("n".utf8))]
        ], kind: .image, text: "n", sourceApp: nil)
    ).clip.id
    try store.setPinned(true, clipID: kept)
    let category = try store.createCategory(name: "Snippets")
    try store.add(clipID: gone, to: category.id)
    try store.add(clipID: kept, to: category.id)
    var tagged = StoreFixtures.text("TypeError: x")
    tagged.tags = [.error]
    let taggedID = try store.insert(tagged).clip.id

    #expect(try store.clearHistory() == 3)

    #expect(blobs.hashes.count == 1)
    #expect(try store.data(of: try store.representations(clipID: kept)[0]) == shared.data)
    #expect(try store.categories().map(\.name) == ["Snippets"])
    #expect(try store.clipIDs(in: category.id) == [kept])
    #expect(try store.tags(of: taggedID).isEmpty)
  }

  /// S18 keeps the last damaged database copy in `damaged/`; it holds
  /// clipboard history, so Clear history removes it too.
  @Test func removingTheDamagedCopyDeletesTheFolderAndNothingElse() throws {
    try StoreFixtures.withTemporaryFolder { folder in
      let damaged = folder.appendingPathComponent("damaged", isDirectory: true)
      try FileManager.default.createDirectory(at: damaged, withIntermediateDirectories: true)
      try Data("old db".utf8).write(to: damaged.appendingPathComponent("tote.sqlite"))
      let other = folder.appendingPathComponent("keep.txt")
      try Data("x".utf8).write(to: other)

      try ClipStore.removeDamagedCopy(in: folder)
      // No folder is not an error.
      try ClipStore.removeDamagedCopy(in: folder)

      #expect(!FileManager.default.fileExists(atPath: damaged.path))
      #expect(FileManager.default.fileExists(atPath: other.path))
    }
  }
}
