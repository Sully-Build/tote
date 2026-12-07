import Foundation
import Testing

@testable import ToteCore

/// What the preview panel reads from the store, per kind, and the limits
/// on it (BUILD_PLAN S11 details; ENV-1 worst-case rule).
@Suite struct StoreShelfSourcePreviewTests {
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

  private static func files(_ count: Int, folder: String = "/Users/ana/Shared") -> NewClip {
    NewClip(
      items: (0..<count).map { index in
        [
          .init(
            type: PasteboardType("public.file-url"),
            data: Data(URL(fileURLWithPath: "\(folder)/File \(index).txt").absoluteString.utf8))
        ]
      },
      kind: .file, text: nil, sourceApp: "com.apple.finder")
  }

  // MARK: text

  @Test func shortTextComesWholeWithItsLengthInScalars() async throws {
    // "a", the thumbs up, and its skin tone: three code points.
    let id = try add(StoreFixtures.text("a👍🏽"))
    let detail = try await source.preview(of: id)
    #expect(detail.text == "a👍🏽")
    #expect(detail.textLength == 3)
  }

  @Test func longTextIsCutToTheLimitButCountedWhole() async throws {
    let id = try add(StoreFixtures.text(String(repeating: "word ", count: 5_000)))
    let detail = try await source.preview(of: id)
    #expect(detail.text?.unicodeScalars.count == PreviewLimits.text)
    #expect(detail.text?.hasPrefix("word word") == true)
    #expect(detail.textLength == 25_000)
  }

  /// ENV-1: the largest text in the worst shape (one line, no separators,
  /// combining marks that make one huge character).
  @Test(arguments: ["one long line", "combining marks"])
  func hugeTextPreviewsWithinBudget(shape: String) async throws {
    let size = 16 * 1024 * 1024
    let text =
      shape == "one long line"
      ? String(repeating: "x", count: size) : "e" + String(repeating: "\u{301}", count: size / 2)
    let id = try add(StoreFixtures.text(text))
    // Measured about 5 ms (SQLite cuts and counts in C). Loading the whole
    // text into Swift and counting it there: about 20 ms more, and 16 MB
    // of memory per preview. The prefix check below catches a missing cut;
    // the budget is the 250 ms floor (ENV-3), so load cannot fail it.
    let detail = try await expectWithinBudget(.milliseconds(250)) {
      try await source.preview(of: id)
    }
    #expect(detail.text?.unicodeScalars.count == PreviewLimits.text)
    #expect(detail.textLength == text.unicodeScalars.count)
  }

  // MARK: image and OCR

  @Test func anImageGivesItsPictureSizeBytesAndOCRText() async throws {
    let png = PreviewFixtures.png(width: 480, height: 320)
    let id = try add(
      NewClip(
        items: [[.init(type: PasteboardType("public.png"), data: png)]], kind: .image,
        text: nil, sourceApp: "com.apple.screencaptureui"))
    try store.recordOCR(.read("Total due\n$42.00"), clipID: id)

    let detail = try await source.preview(of: id)
    let picture = try #require(detail.picture)
    #expect(picture.pixelWidth == 480)
    #expect(picture.pixelHeight == 320)
    #expect(picture.byteCount == png.count)
    #expect(picture.image?.width == 480)
    #expect(detail.ocrText == "Total due\n$42.00")
    #expect(detail.ocrLength == 16)
    #expect(detail.ocrState == .done)
  }

  @Test func anImageWaitingForOCRSaysSo() async throws {
    let id = try add(StoreFixtures.image(bytes: 100))
    let detail = try await source.preview(of: id)
    #expect(detail.ocrState == .pending)
    #expect(detail.ocrText == nil)
    // The fixture bytes are not a real picture: no image, still a size.
    #expect(detail.picture?.image == nil)
    #expect(detail.picture?.byteCount == 100)
  }

  @Test func theFirstPictureTypeWinsOverLaterOnes() async throws {
    let png = PreviewFixtures.png(width: 20, height: 10)
    let id = try add(
      NewClip(
        items: [
          [
            .init(type: PasteboardType("com.example.private"), data: Data(count: 5)),
            .init(type: PasteboardType("public.png"), data: png),
            .init(type: PasteboardType("public.tiff"), data: Data(count: 9)),
          ]
        ], kind: .image, text: nil, sourceApp: nil))
    let detail = try await source.preview(of: id)
    #expect(detail.picture?.byteCount == png.count)
    #expect(detail.picture?.pixelWidth == 20)
  }

  // MARK: files

  @Test func filesListNamesCountAndTheFolderOfTheFirst() async throws {
    let id = try add(Self.files(3))
    let detail = try await source.preview(of: id)
    #expect(detail.fileNames == ["File 0.txt", "File 1.txt", "File 2.txt"])
    #expect(detail.fileCount == 3)
    #expect(detail.folder == "/Users/ana/Shared")
  }

  /// S10 review finding 2: a copy of many files is counted up to a cap, so
  /// the read stays bounded.
  @Test func aHugeFileCopyListsTheLimitAndCountsToTheCap() async throws {
    let id = try add(Self.files(PreviewLimits.fileCountCap + 500))
    // Measured about 1 ms; reading every file row instead takes about
    // 26 ms here and grows with the copy. The counts below catch a lost
    // limit even when the machine is fast; the budget is the 250 ms floor
    // (ENV-3), so load cannot fail it.
    let detail = try await expectWithinBudget(.milliseconds(250)) {
      try await source.preview(of: id)
    }
    #expect(detail.fileNames.count == PreviewLimits.fileNames)
    #expect(detail.fileCount == PreviewLimits.fileCountCap + 1)
  }

  // MARK: link, categories, missing

  @Test func aLinkTakesItsTitleFromTheURLName() async throws {
    let id = try add(
      NewClip(
        items: [
          [
            .init(
              type: PasteboardType("public.url"), data: Data("https://example.com/a".utf8)),
            .init(type: PasteboardType("public.url-name"), data: Data("  Getting started\n".utf8)),
          ]
        ], kind: .link, text: "https://example.com/a", sourceApp: "com.example.browser"))
    let detail = try await source.preview(of: id)
    #expect(detail.linkTitle == "Getting started")
  }

  @Test func aLinkWithoutAURLNameHasNoTitle() async throws {
    let id = try add(
      NewClip(
        items: [[.init(type: PasteboardType("public.url"), data: Data("https://a.b".utf8))]],
        kind: .link, text: "https://a.b", sourceApp: nil))
    #expect(try await source.preview(of: id).linkTitle == nil)
  }

  @Test func aVeryLongTitleIsReadOnlyToTheByteLimit() async throws {
    let id = try add(
      NewClip(
        items: [
          [
            .init(type: PasteboardType("public.url"), data: Data("https://a.b".utf8)),
            // A two-byte letter cut in half at the limit must not leave
            // a broken character.
            .init(
              type: PasteboardType("public.url-name"),
              data: Data(("a" + String(repeating: "é", count: 4_000)).utf8)),
          ]
        ], kind: .link, text: "https://a.b", sourceApp: nil))
    let title = try #require(try await source.preview(of: id).linkTitle)
    #expect(title.utf8.count <= PreviewLimits.linkTitleBytes)
    #expect(title.utf8.count >= PreviewLimits.linkTitleBytes - 1)
    #expect(!title.contains("\u{FFFD}"))
  }

  @Test func categoriesAreReadAndWritten() async throws {
    let id = try add(StoreFixtures.text("hello"))
    let brand = try store.createCategory(name: "Brand")
    let replies = try store.createCategory(name: "Replies")
    #expect(try await source.preview(of: id).categoryIDs == [])

    try await source.setCategory(brand.id, member: true, clipID: id)
    try await source.setCategory(replies.id, member: true, clipID: id)
    try await source.setCategory(brand.id, member: false, clipID: id)
    #expect(try await source.preview(of: id).categoryIDs == [replies.id])
  }

  @Test func aDeletedClipThrowsNotFound() async throws {
    await #expect(throws: ClipStoreError.clipNotFound(99)) {
      try await source.preview(of: 99)
    }
  }
}
