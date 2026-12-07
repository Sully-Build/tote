import Foundation
import Testing

@testable import ToteCore

@Suite struct ClipStoreSweepTests {
  let clock = ManualClock()
  let blobs = FakeBlobStore()

  @Test(arguments: [
    (Retention.days7, 7), (.days15, 15), (.days30, 30), (.days90, 90),
  ])
  func aClipIsKeptUpToItsRetentionAndSweptAfter(retention: Retention, days: Double) throws {
    let store = try StoreFixtures.inMemoryStore(clock: clock, blobs: blobs)
    let id = try store.insert(StoreFixtures.text("old")).clip.id

    clock.advance(days: days)
    #expect(try store.sweep(retention: retention) == 0)
    #expect(try store.clip(id: id) != nil)

    clock.advance(seconds: 1)
    #expect(try store.sweep(retention: retention) == 1)
    #expect(try store.clip(id: id) == nil)
  }

  @Test func foreverSweepsNothing() throws {
    let store = try StoreFixtures.inMemoryStore(clock: clock, blobs: blobs)
    try store.insert(StoreFixtures.text("ancient"))
    clock.advance(days: 10 * 365)

    #expect(try store.sweep(retention: .forever) == 0)
    #expect(try store.clipCount() == 1)
  }

  @Test func theDefaultRetentionIsThirtyDays() {
    #expect(Retention.default == .days30)
  }

  @Test func pinnedAndFavouriteClipsSurviveTheSweep() throws {
    let store = try StoreFixtures.inMemoryStore(clock: clock, blobs: blobs)
    let pinned = try store.insert(StoreFixtures.text("pinned")).clip.id
    let favourite = try store.insert(StoreFixtures.text("favourite")).clip.id
    let plain = try store.insert(StoreFixtures.text("plain")).clip.id
    try store.setPinned(true, clipID: pinned)
    try store.setFavourite(true, clipID: favourite)
    clock.advance(days: 400)

    #expect(try store.sweep(retention: .days7) == 1)

    #expect(try store.clip(id: pinned) != nil)
    #expect(try store.clip(id: favourite) != nil)
    #expect(try store.clip(id: plain) == nil)
  }

  @Test func aRepeatCopyRestartsTheRetentionClock() throws {
    let store = try StoreFixtures.inMemoryStore(clock: clock, blobs: blobs)
    let id = try store.insert(StoreFixtures.text("still used")).clip.id
    clock.advance(days: 6)
    try store.insert(StoreFixtures.text("still used"))
    clock.advance(days: 6)

    #expect(try store.sweep(retention: .days7) == 0)
    #expect(try store.clip(id: id) != nil)
  }

  @Test func sweepingAClipRemovesItsBlobsAndCategoryLinks() throws {
    let store = try StoreFixtures.inMemoryStore(clock: clock, blobs: blobs)
    let id = try store.insert(StoreFixtures.image(bytes: 50_000)).clip.id
    let category = try store.createCategory(name: "Snippets")
    try store.add(clipID: id, to: category.id)
    clock.advance(days: 31)

    try store.sweep(retention: .days30)

    #expect(blobs.hashes.isEmpty)
    #expect(try store.clipIDs(in: category.id).isEmpty)
    #expect(try store.representations(clipID: id).isEmpty)
  }

  @Test func aBlobStillUsedByAKeptClipIsNotRemoved() throws {
    let store = try StoreFixtures.inMemoryStore(clock: clock, blobs: blobs)
    let image = StoreFixtures.image(bytes: 50_000).items[0][0]
    let old = try store.insert(
      NewClip(items: [[image]], kind: .image, text: nil, sourceApp: nil)
    )
    .clip.id
    let kept = try store.insert(
      NewClip(
        items: [
          [image, .init(type: PasteboardType("public.utf8-plain-text"), data: Data("name".utf8))]
        ],
        kind: .image, text: "name", sourceApp: nil)
    ).clip.id
    try store.setPinned(true, clipID: kept)
    clock.advance(days: 31)

    try store.sweep(retention: .days30)

    #expect(try store.clip(id: old) == nil)
    #expect(blobs.hashes.count == 1)
    #expect(try store.data(of: try store.representations(clipID: kept)[0]) == image.data)
  }

  /// A crash between a blob write and its database row leaves a file no
  /// clip uses. The next sweep removes it.
  @Test func theSweepRemovesOrphanBlobs() throws {
    let store = try StoreFixtures.inMemoryStore(clock: clock, blobs: blobs)
    let orphan = String(repeating: "ab", count: 32)
    try blobs.write(Data("left behind".utf8), hash: orphan)
    let used = try store.insert(StoreFixtures.image(bytes: 50_000)).clip.id

    try store.sweep(retention: .forever)

    #expect(!blobs.hashes.contains(orphan))
    #expect(blobs.hashes.count == 1)
    #expect(try store.clip(id: used) != nil)
  }

  @Test func deletingAClipRemovesItAndItsUnsharedBlobs() throws {
    let store = try StoreFixtures.inMemoryStore(clock: clock, blobs: blobs)
    let id = try store.insert(StoreFixtures.image(bytes: 50_000)).clip.id

    try store.deleteClip(id: id)

    #expect(try store.clip(id: id) == nil)
    #expect(blobs.hashes.isEmpty)
  }

  @Test func deletingAClipKeepsABlobAnotherClipStillUses() throws {
    let store = try StoreFixtures.inMemoryStore(clock: clock, blobs: blobs)
    let image = StoreFixtures.image(bytes: 50_000).items[0][0]
    let deleted = try store.insert(
      NewClip(items: [[image]], kind: .image, text: nil, sourceApp: nil)
    ).clip.id
    let kept = try store.insert(
      NewClip(
        items: [
          [image, .init(type: PasteboardType("public.utf8-plain-text"), data: Data("name".utf8))]
        ],
        kind: .image, text: "name", sourceApp: nil)
    ).clip.id

    try store.deleteClip(id: deleted)

    #expect(try store.data(of: try store.representations(clipID: kept)[0]) == image.data)
  }

  @Test func changingAClipThatIsNotStoredThrows() throws {
    let store = try StoreFixtures.inMemoryStore(clock: clock, blobs: blobs)

    #expect(throws: ClipStoreError.clipNotFound(42)) { try store.setPinned(true, clipID: 42) }
    #expect(throws: ClipStoreError.clipNotFound(42)) { try store.deleteClip(id: 42) }
  }
}
