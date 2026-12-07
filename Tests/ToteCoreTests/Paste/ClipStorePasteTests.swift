import Foundation
import Testing

@testable import ToteCore

/// Reading a stored clip back whole, for paste (in-memory store, no disk).
@Suite struct ClipStorePasteTests {
  static let plain = PasteboardType("public.utf8-plain-text")
  static let png = PasteboardType("public.png")
  static let fileURL = PasteboardType("public.file-url")

  @Test func contentGivesBackEveryItemAndTypeInOrderWithBlobData() throws {
    let store = try StoreFixtures.inMemoryStore()
    // Bigger than the inline limit, so it is read from the blob store.
    let big = Data(repeating: 0xAB, count: ClipStore.inlineLimit + 1)
    let copy = NewClip(
      items: [
        [.init(type: Self.png, data: big), .init(type: Self.plain, data: Data("shot".utf8))],
        [.init(type: Self.fileURL, data: Data("file:///b".utf8))],
      ],
      kind: .image, text: "shot", sourceApp: nil)
    let id = try store.insert(copy).clip.id
    #expect(
      try store.content(of: id)
        == ClipContent(
          items: [
            [.init(type: Self.png, data: big), .init(type: Self.plain, data: Data("shot".utf8))],
            [.init(type: Self.fileURL, data: Data("file:///b".utf8))],
          ],
          text: "shot"))
  }

  @Test func contentOfAMissingClipThrows() throws {
    let store = try StoreFixtures.inMemoryStore()
    #expect(throws: ClipStoreError.clipNotFound(42)) { try store.content(of: 42) }
  }

  /// Ctrl+Cmd+1 pastes index 0, the newest; Ctrl+Cmd+0 index 9, the tenth.
  @Test func recentContentCountsFromTheNewest() throws {
    let clock = ManualClock()
    let store = try StoreFixtures.inMemoryStore(clock: clock)
    for n in 1...11 {
      try store.insert(StoreFixtures.text("clip \(n)"))
      clock.advance(seconds: 1)
    }
    #expect(try store.recentContent(at: 0)?.text == "clip 11")
    #expect(try store.recentContent(at: 1)?.text == "clip 10")
    #expect(try store.recentContent(at: 9)?.text == "clip 2")
  }

  @Test func recentContentPastTheHistoryIsNil() throws {
    let store = try StoreFixtures.inMemoryStore()
    #expect(try store.recentContent(at: 0) == nil)
    try store.insert(StoreFixtures.text("only"))
    #expect(try store.recentContent(at: 0)?.text == "only")
    #expect(try store.recentContent(at: 1) == nil)
    #expect(try store.recentContent(at: -1) == nil)
  }
}
