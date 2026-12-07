import Foundation
import Testing

@testable import ToteCore

/// The drag plan read from the store: the shelf asks for it inside the
/// mouse event that starts a drag.
@Suite struct StoreDragSourceTests {
  static let plain = PasteboardType("public.utf8-plain-text")
  static let png = PasteboardType("public.png")
  static let fileURL = PasteboardType("public.file-url")

  static func store() throws -> (ClipStore, FakeBlobStore) {
    let blobs = FakeBlobStore()
    return (
      try ClipStore.inMemory(blobs: blobs, now: { Date(timeIntervalSince1970: 1_800_000_000) }),
      blobs
    )
  }

  @Test func aTextClipOffersItsStoredBytes() throws {
    let (store, _) = try Self.store()
    let clip = try store.insert(
      NewClip(
        items: [[PasteboardRepresentation(type: Self.plain, data: Data("hello".utf8))]],
        kind: .text, text: "hello", sourceApp: "com.example.notes")
    ).clip
    let plan = try StoreDragSource(store: store).dragPlan(for: clip.id)
    #expect(
      plan
        == DragPlan(items: [
          DragItem(representations: [
            DragRepresentation(type: Self.plain, data: .bytes(Data("hello".utf8)))
          ])
        ]))
  }

  @Test func aLargeImageIsOfferedByItsBlobPathAndPromisedAsAFile() throws {
    let (store, blobs) = try Self.store()
    let picture = Data(repeating: 7, count: ClipStore.inlineLimit + 1)
    let clip = try store.insert(
      NewClip(
        items: [[PasteboardRepresentation(type: Self.png, data: picture)]], kind: .image,
        text: nil, sourceApp: nil, isScreenshot: true)
    ).clip
    let hash = try #require(blobs.hashes.first)
    let url = blobs.url(for: hash)
    let plan = try StoreDragSource(store: store).dragPlan(for: clip.id)
    #expect(
      plan
        == DragPlan(items: [
          DragItem(
            representations: [DragRepresentation(type: Self.png, data: .blob(url))],
            filePromise: DragFilePromise(
              fileType: Self.png, fileName: "Screenshot.png", data: .blob(url)))
        ]))
  }

  @Test func aDeletedClipHasNothingToDrag() throws {
    let (store, _) = try Self.store()
    #expect(try StoreDragSource(store: store).dragPlan(for: 42) == nil)
  }

  /// Worst case (AGENTS.md): one copy of many files, read inside a mouse
  /// event on the main thread. Measured in a debug build: about 45 ms at
  /// the limit; over it, about 30 ms, because the read stops after
  /// `itemLimit + 1` items (reading all 100,000 takes about 650 ms).
  @Test func aCopyAtTheItemLimitIsReadWithinBudget() throws {
    let (store, _) = try Self.store()
    let clip = try store.insert(Self.files(DragPlanner.itemLimit)).clip
    let source = StoreDragSource(store: store)
    let plan = try expectWithinBudget(.milliseconds(400)) { try source.dragPlan(for: clip.id) }
    #expect(plan?.items.count == DragPlanner.itemLimit)
  }

  @Test func aCopyOverTheItemLimitStopsReadingEarly() throws {
    let (store, _) = try Self.store()
    let clip = try store.insert(Self.files(100_000)).clip
    let source = StoreDragSource(store: store)
    let plan = try expectWithinBudget(.milliseconds(250)) { try source.dragPlan(for: clip.id) }
    #expect(plan == nil)
  }

  /// The read stops after `itemLimit + 1` items, so a copy 20 times larger
  /// costs SQLite the same work (ENV-4). Unlike the time budget above, this
  /// does not depend on the machine: a read of every row takes 20 times the
  /// steps on any machine, under any load.
  @Test func aCopyOverTheItemLimitCostsTheSameWorkAsOneJustOverIt() throws {
    let (store, _) = try Self.store()
    let justOver = try store.insert(Self.files(DragPlanner.itemLimit + 1)).clip
    let huge = try store.insert(Self.files(100_000)).clip
    let source = StoreDragSource(store: store)
    let meter = StoreWorkMeter(store)

    let small = try meter.work { try source.dragPlan(for: justOver.id) }
    let big = try meter.work { try source.dragPlan(for: huge.id) }

    #expect(small.value == nil && big.value == nil)
    #expect(small.steps > 0)
    #expect(
      big.steps <= small.steps + small.steps / 4,
      "\(big.steps) steps for 100,000 files, \(small.steps) for \(DragPlanner.itemLimit + 1)")
  }

  static func files(_ count: Int) -> NewClip {
    let items = (0..<count).map { index in
      [
        PasteboardRepresentation(
          type: fileURL, data: Data("file:///Users/me/Folder/file-\(index).txt".utf8)),
        PasteboardRepresentation(type: plain, data: Data("file-\(index).txt".utf8)),
      ]
    }
    return NewClip(items: items, kind: .file, text: nil, sourceApp: "com.apple.finder")
  }
}
