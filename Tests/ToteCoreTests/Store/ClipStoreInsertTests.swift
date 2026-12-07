import Foundation
import Testing

@testable import ToteCore

@Suite struct ClipStoreInsertTests {
  let clock = ManualClock()
  let blobs = FakeBlobStore()

  @Test func aNewCopyIsStoredWithItsTextKindSourceAppAndTime() throws {
    let store = try StoreFixtures.inMemoryStore(clock: clock, blobs: blobs)

    let result = try store.insert(StoreFixtures.text("hello world", app: "com.apple.Safari"))

    #expect(result.isNew)
    let stored = try #require(try store.clip(id: result.clip.id))
    #expect(stored == result.clip)
    #expect(stored.text == "hello world")
    #expect(stored.kind == .text)
    #expect(stored.sourceApp == "com.apple.Safari")
    #expect(stored.copiedAt == clock.now)
    #expect(!stored.isPinned && !stored.isFavourite)
    // From `shasum -a 256` over u64be(22) "public.utf8-plain-text" u64be(11) "hello world".
    #expect(
      stored.contentHash == "fb9c9802736c65e94970515ab97d90cd84fc9fb9d6505034ed065435d100a4d2")
  }

  @Test func copyingTheSameContentAgainBumpsItsTimeAndAddsNoClip() throws {
    let store = try StoreFixtures.inMemoryStore(clock: clock, blobs: blobs)
    let first = try store.insert(StoreFixtures.text("same"))
    clock.advance(seconds: 90)

    let again = try store.insert(StoreFixtures.text("same", app: "com.other.app"))

    #expect(!again.isNew)
    #expect(again.clip.id == first.clip.id)
    #expect(again.clip.copiedAt == clock.now)
    #expect(again.clip.sourceApp == "com.example.editor")
    #expect(try store.clipCount() == 1)
  }

  @Test func aRepeatCopyKeepsPinFavouriteAndOCRText() throws {
    let store = try StoreFixtures.inMemoryStore(clock: clock, blobs: blobs)
    let id = try store.insert(StoreFixtures.text("keep my flags")).clip.id
    try store.setPinned(true, clipID: id)
    try store.setFavourite(true, clipID: id)
    try store.setOCRText("seen in image", clipID: id)

    let again = try store.insert(StoreFixtures.text("keep my flags")).clip

    #expect(again.isPinned && again.isFavourite)
    #expect(again.ocrText == "seen in image")
  }

  /// Table: which pairs of copies are the same clip.
  @Test(arguments: [
    // Same types in another order: same clip.
    (
      [("public.utf8-plain-text", "a"), ("public.html", "<b>a</b>")],
      [("public.html", "<b>a</b>"), ("public.utf8-plain-text", "a")], true
    ),
    // One more type: a new clip.
    (
      [("public.utf8-plain-text", "a")], [("public.utf8-plain-text", "a"), ("public.html", "a")],
      false
    ),
    // Same bytes under another type: a new clip.
    ([("public.utf8-plain-text", "a")], [("public.html", "a")], false),
    // Bytes that move across the type/data border: a new clip.
    ([("ab", "c")], [("a", "bc")], false),
    // One byte different: a new clip.
    ([("public.utf8-plain-text", "abc")], [("public.utf8-plain-text", "abd")], false),
  ])
  func dedupeCoversEveryRepresentation(
    first: [(String, String)], second: [(String, String)], same: Bool
  )
    throws
  {
    let store = try StoreFixtures.inMemoryStore(clock: clock, blobs: blobs)
    func clip(_ parts: [(String, String)]) -> NewClip {
      NewClip(
        representations: parts.map { PasteboardRepresentation(type: $0.0, data: Data($0.1.utf8)) },
        kind: .text, text: nil, sourceApp: nil)
    }

    let a = try store.insert(clip(first)).clip.id
    let b = try store.insert(clip(second)).clip.id

    #expect((a == b) == same)
  }

  @Test func aCopyWithNoRepresentationIsRefused() throws {
    let store = try StoreFixtures.inMemoryStore(clock: clock, blobs: blobs)
    let empty = NewClip(representations: [], kind: .text, text: nil, sourceApp: nil)

    #expect(throws: ClipStoreError.emptyClip) { try store.insert(empty) }
    #expect(try store.clipCount() == 0)
  }

  @Test func everyRepresentationIsKeptInPasteboardOrder() throws {
    let store = try StoreFixtures.inMemoryStore(clock: clock, blobs: blobs)
    let html = Data("<b>bold</b>".utf8)
    let plain = Data("bold".utf8)
    let rtf = Data("{\\rtf1 bold}".utf8)
    let id = try store.insert(
      NewClip(
        representations: [
          .init(type: "public.html", data: html),
          .init(type: "public.utf8-plain-text", data: plain),
          .init(type: "public.rtf", data: rtf),
        ], kind: .text, text: "bold", sourceApp: nil)
    ).clip.id

    let stored = try store.representations(clipID: id)

    #expect(
      stored == [
        StoredRepresentation(type: "public.html", byteCount: html.count, content: .inline(html)),
        StoredRepresentation(
          type: "public.utf8-plain-text", byteCount: plain.count, content: .inline(plain)),
        StoredRepresentation(type: "public.rtf", byteCount: rtf.count, content: .inline(rtf)),
      ])
  }

  @Test func dataOverTheInlineLimitGoesToABlobNamedByItsHash() throws {
    let store = try StoreFixtures.inMemoryStore(clock: clock, blobs: blobs)
    let small = StoreFixtures.image(bytes: ClipStore.inlineLimit)
    let large = StoreFixtures.image(bytes: ClipStore.inlineLimit + 1)

    let smallID = try store.insert(small).clip.id
    let largeID = try store.insert(large).clip.id

    let smallContent = try store.representations(clipID: smallID).map { $0.content }
    #expect(smallContent == [StoredRepresentation.Content.inline(small.representations[0].data)])
    let largeData = large.representations[0].data
    // From `shasum -a 256` over the same 16385 bytes.
    let hash = "039f19eff95d1a9908bc039b99e55aa1994a712da7be83e530f96ee07f9dea56"
    #expect(blobs.hashes == [hash])
    #expect(
      try store.representations(clipID: largeID)
        == [
          StoredRepresentation(
            type: "public.png", byteCount: largeData.count,
            content: .blob(hash: hash, url: blobs.url(for: hash)))
        ])
    #expect(try store.data(of: try store.representations(clipID: largeID)[0]) == largeData)
  }

  @Test func twoClipsThatShareLargeBytesShareOneBlob() throws {
    let store = try StoreFixtures.inMemoryStore(clock: clock, blobs: blobs)
    let image = StoreFixtures.image(bytes: 40_000).representations[0]
    let withPNGOnly = NewClip(representations: [image], kind: .image, text: nil, sourceApp: nil)
    let withName = NewClip(
      representations: [image, .init(type: "public.utf8-plain-text", data: Data("shot.png".utf8))],
      kind: .image, text: "shot.png", sourceApp: nil)

    try store.insert(withPNGOnly)
    try store.insert(withName)

    #expect(try store.clipCount() == 2)
    #expect(blobs.hashes.count == 1)
  }

  @Test func recentClipsAreNewestCopyFirst() throws {
    let store = try StoreFixtures.inMemoryStore(clock: clock, blobs: blobs)
    let a = try store.insert(StoreFixtures.text("a")).clip.id
    clock.advance(seconds: 1)
    let b = try store.insert(StoreFixtures.text("b")).clip.id
    clock.advance(seconds: 1)
    let c = try store.insert(StoreFixtures.text("c")).clip.id
    clock.advance(seconds: 1)
    try store.insert(StoreFixtures.text("a"))

    #expect(try store.recentClips(limit: 10).map { $0.id } == [a, c, b])
    #expect(try store.recentClips(limit: 2).map { $0.id } == [a, c])
  }
}
