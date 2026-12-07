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
    // From `shasum -a 256` over u64be(1 item) u64be(1 type)
    // u64be(22) "public.utf8-plain-text" u64be(11) "hello world".
    #expect(
      stored.contentHash == "920533dfbdd8e99b256e8fd7f0dfeabd0c3529dbc254aa1963b0298b51415f42")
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

  /// A copy as a list of pasteboard items; each item is a list of (type, bytes).
  typealias CopyItems = [[(String, String)]]

  /// Table: which pairs of copies are the same clip. Typed on its own so
  /// the type checker does not time out on the literal.
  static let dedupeCases: [(CopyItems, CopyItems, Bool)] = [
    // Same types in another order inside one item: same clip.
    (
      [[("public.utf8-plain-text", "a"), ("public.html", "<b>a</b>")]],
      [[("public.html", "<b>a</b>"), ("public.utf8-plain-text", "a")]], true
    ),
    // One more type: a new clip.
    (
      [[("public.utf8-plain-text", "a")]],
      [[("public.utf8-plain-text", "a"), ("public.html", "a")]],
      false
    ),
    // Same bytes under another type: a new clip.
    ([[("public.utf8-plain-text", "a")]], [[("public.html", "a")]], false),
    // Bytes that move across the type/data border: a new clip.
    ([[("ab", "c")]], [[("a", "bc")]], false),
    // One byte different: a new clip.
    ([[("public.utf8-plain-text", "abc")]], [[("public.utf8-plain-text", "abd")]], false),
    // A type that moves from one item to the other: a new clip.
    ([[("A", "x"), ("B", "y")], [("A", "z")]], [[("A", "x")], [("A", "z"), ("B", "y")]], false),
    // The same items in another order (files copied in another order): a new clip.
    (
      [[("public.file-url", "1")], [("public.file-url", "2")]],
      [[("public.file-url", "2")], [("public.file-url", "1")]], false
    ),
    // The item border moves by one type (S2 review finding 5). Without the
    // per-item type count in the hash these two give the same byte stream.
    ([[("A", "x")], [("B", "y"), ("C", "z")]], [[("A", "x"), ("B", "y")], [("C", "z")]], false),
    // One item with two types against two items with one type each: a new clip.
    ([[("A", "x"), ("B", "y")]], [[("A", "x")], [("B", "y")]], false),
  ]

  @Test(arguments: dedupeCases)
  func dedupeCoversEveryItemAndRepresentation(
    first: CopyItems, second: CopyItems, same: Bool
  ) throws {
    let store = try StoreFixtures.inMemoryStore(clock: clock, blobs: blobs)
    func clip(_ items: CopyItems) -> NewClip {
      NewClip(
        items: items.map { item in
          item.map { PasteboardRepresentation(type: PasteboardType($0.0), data: Data($0.1.utf8)) }
        },
        kind: .text, text: nil, sourceApp: nil)
    }

    let a = try store.insert(clip(first)).clip.id
    let b = try store.insert(clip(second)).clip.id

    #expect((a == b) == same)
  }

  @Test func aCopyWithNoRepresentationIsRefused() throws {
    let store = try StoreFixtures.inMemoryStore(clock: clock, blobs: blobs)
    let empty = NewClip(items: [], kind: .text, text: nil, sourceApp: nil)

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
        items: [
          [
            .init(type: PasteboardType("public.html"), data: html),
            .init(type: PasteboardType("public.utf8-plain-text"), data: plain),
            .init(type: PasteboardType("public.rtf"), data: rtf),
          ]
        ], kind: .text, text: "bold", sourceApp: nil)
    ).clip.id

    let stored = try store.representations(clipID: id)

    #expect(
      stored == [
        StoredRepresentation(
          item: 0, type: PasteboardType("public.html"), byteCount: html.count,
          content: .inline(html)),
        StoredRepresentation(
          item: 0, type: PasteboardType("public.utf8-plain-text"), byteCount: plain.count,
          content: .inline(plain)),
        StoredRepresentation(
          item: 0, type: PasteboardType("public.rtf"), byteCount: rtf.count, content: .inline(rtf)),
      ])
  }

  /// A copy of two files is two pasteboard items. Paste and drag-out must
  /// give them back as two items, in order.
  @Test func aCopyOfSeveralItemsReadsBackItemByItemInOrder() throws {
    let store = try StoreFixtures.inMemoryStore(clock: clock, blobs: blobs)
    let first = Data("file:///a.png".utf8)
    let firstName = Data("a.png".utf8)
    let second = Data("file:///b.pdf".utf8)
    let secondName = Data("b.pdf".utf8)
    let id = try store.insert(
      NewClip(
        items: [
          [
            .init(type: PasteboardType("public.file-url"), data: first),
            .init(type: PasteboardType("public.utf8-plain-text"), data: firstName),
          ],
          [
            .init(type: PasteboardType("public.file-url"), data: second),
            .init(type: PasteboardType("public.utf8-plain-text"), data: secondName),
          ],
        ], kind: .file, text: nil, sourceApp: nil)
    ).clip.id

    #expect(
      try store.representations(clipID: id) == [
        StoredRepresentation(
          item: 0, type: PasteboardType("public.file-url"), byteCount: first.count,
          content: .inline(first)),
        StoredRepresentation(
          item: 0, type: PasteboardType("public.utf8-plain-text"), byteCount: firstName.count,
          content: .inline(firstName)),
        StoredRepresentation(
          item: 1, type: PasteboardType("public.file-url"), byteCount: second.count,
          content: .inline(second)),
        StoredRepresentation(
          item: 1, type: PasteboardType("public.utf8-plain-text"), byteCount: secondName.count,
          content: .inline(secondName)),
      ])
  }

  /// An item with no data has nothing to paste back, so it is not kept.
  @Test func emptyItemsAreDroppedAndACopyOfOnlyEmptyItemsIsRefused() throws {
    let store = try StoreFixtures.inMemoryStore(clock: clock, blobs: blobs)
    let data = Data("x".utf8)
    let id = try store.insert(
      NewClip(
        items: [[], [.init(type: PasteboardType("public.utf8-plain-text"), data: data)]],
        kind: .text, text: "x",
        sourceApp: nil)
    ).clip.id

    #expect(
      try store.representations(clipID: id) == [
        StoredRepresentation(
          item: 0, type: PasteboardType("public.utf8-plain-text"), byteCount: 1,
          content: .inline(data))
      ])
    #expect(throws: ClipStoreError.emptyClip) {
      try store.insert(NewClip(items: [[], []], kind: .text, text: nil, sourceApp: nil))
    }
  }

  /// AGENTS.md rule 6, second guard: capture skips these, and the store
  /// refuses them too, so a caller that forgets the filter stores nothing.
  @Test(arguments: [PasteboardType.concealed, .transient, .autoGenerated])
  func aCopyMarkedNeverStoreIsRefusedWithoutWritingAnything(marker: PasteboardType) throws {
    let store = try StoreFixtures.inMemoryStore(clock: clock, blobs: blobs)
    let big = Data(repeating: 1, count: ClipStore.inlineLimit + 1)
    let copy = NewClip(
      items: [
        [.init(type: PasteboardType("public.png"), data: big)],
        [
          .init(type: PasteboardType("public.utf8-plain-text"), data: Data("secret".utf8)),
          .init(type: marker, data: Data()),
        ],
      ], kind: .image, text: "secret", sourceApp: nil)

    #expect(throws: ClipStoreError.neverStoredType(marker)) { try store.insert(copy) }
    #expect(try store.clipCount() == 0)
    #expect(blobs.hashes.isEmpty)
  }

  /// The store has no list of its own: it refuses exactly what capture
  /// skips, so a marker added to capture's list is refused here too.
  @Test func theStoreRefusesEveryTypeCaptureNeverStores() throws {
    let store = try StoreFixtures.inMemoryStore(clock: clock, blobs: blobs)
    for marker in ClipboardWatcher.neverStoredTypes {
      let copy = NewClip(
        items: [[.init(type: marker, data: Data())]], kind: .text, text: nil, sourceApp: nil)
      #expect(throws: ClipStoreError.neverStoredType(marker)) { try store.insert(copy) }
    }
    #expect(try store.clipCount() == 0)
  }

  @Test func theSourceAppNameIsStoredAndKeptOnARepeatCopy() throws {
    let store = try StoreFixtures.inMemoryStore(clock: clock, blobs: blobs)
    var copy = StoreFixtures.text("from safari", app: "com.apple.Safari")
    copy.sourceAppName = "Safari"
    let first = try store.insert(copy).clip
    copy.sourceAppName = "Safari Technology Preview"

    let again = try store.insert(copy).clip

    #expect(first.sourceAppName == "Safari")
    #expect(try store.clip(id: first.id)?.sourceAppName == "Safari")
    #expect(again.sourceAppName == "Safari")
  }

  @Test func dataOverTheInlineLimitGoesToABlobNamedByItsHash() throws {
    let store = try StoreFixtures.inMemoryStore(clock: clock, blobs: blobs)
    let small = StoreFixtures.image(bytes: ClipStore.inlineLimit)
    let large = StoreFixtures.image(bytes: ClipStore.inlineLimit + 1)

    let smallID = try store.insert(small).clip.id
    let largeID = try store.insert(large).clip.id

    let smallContent = try store.representations(clipID: smallID).map { $0.content }
    #expect(smallContent == [StoredRepresentation.Content.inline(small.items[0][0].data)])
    let largeData = large.items[0][0].data
    // From `shasum -a 256` over the same 16385 bytes.
    let hash = "039f19eff95d1a9908bc039b99e55aa1994a712da7be83e530f96ee07f9dea56"
    #expect(blobs.hashes == [hash])
    #expect(
      try store.representations(clipID: largeID)
        == [
          StoredRepresentation(
            item: 0, type: PasteboardType("public.png"), byteCount: largeData.count,
            content: .blob(hash: hash, url: blobs.url(for: hash)))
        ])
    #expect(try store.data(of: try store.representations(clipID: largeID)[0]) == largeData)
  }

  @Test func twoClipsThatShareLargeBytesShareOneBlob() throws {
    let store = try StoreFixtures.inMemoryStore(clock: clock, blobs: blobs)
    let image = StoreFixtures.image(bytes: 40_000).items[0][0]
    let withPNGOnly = NewClip(items: [[image]], kind: .image, text: nil, sourceApp: nil)
    let withName = NewClip(
      items: [
        [image, .init(type: PasteboardType("public.utf8-plain-text"), data: Data("shot.png".utf8))]
      ],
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
