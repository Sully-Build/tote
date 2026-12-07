import Foundation
import GRDB
import Testing

@testable import ToteCore

/// The store fields S14 adds: which image clips still wait for OCR, the OCR
/// result, and the screenshot flag.
@Suite struct ClipStoreOCRTests {
  let clock = ManualClock()

  private func matches(_ store: ClipStore, _ term: String) throws -> [Clip.ID] {
    try store.database.read { db in
      try Int64.fetchAll(
        db, sql: "SELECT rowid FROM clips_fts WHERE clips_fts MATCH ? ORDER BY rowid",
        arguments: ["\"\(term)\""])
    }
  }

  @Test func aNewImageClipWaitsForOCRAndATextClipDoesNot() throws {
    let store = try StoreFixtures.inMemoryStore(clock: clock)
    let image = try store.insert(StoreFixtures.image(bytes: 100)).clip
    let text = try store.insert(StoreFixtures.text("hello")).clip

    #expect(image.ocrState == .pending)
    #expect(text.ocrState == nil)
  }

  @Test func theNewestWaitingClipComesFirstAndNoneWhenAllAreRead() throws {
    let store = try StoreFixtures.inMemoryStore(clock: clock)
    let older = try store.insert(StoreFixtures.image(bytes: 100, seed: 1)).clip.id
    clock.advance(seconds: 1)
    try store.insert(StoreFixtures.text("not an image"))
    clock.advance(seconds: 1)
    let newer = try store.insert(StoreFixtures.image(bytes: 100, seed: 2)).clip.id

    #expect(try store.nextClipAwaitingOCR() == newer)
    try store.recordOCR(.read("first"), clipID: newer)
    #expect(try store.nextClipAwaitingOCR() == older)
    try store.recordOCR(.failed, clipID: older)
    #expect(try store.nextClipAwaitingOCR() == nil)
  }

  @Test func readTextIsStoredAndFoundBySearch() throws {
    let store = try StoreFixtures.inMemoryStore(clock: clock)
    let id = try store.insert(StoreFixtures.image(bytes: 100)).clip.id

    try store.recordOCR(.read("Invoice number 48213"), clipID: id)

    let clip = try #require(try store.clip(id: id))
    #expect(clip.ocrState == .done)
    #expect(clip.ocrText == "Invoice number 48213")
    #expect(try matches(store, "48213") == [id])
  }

  @Test(arguments: ["", "  \n\t "])
  func anImageWithNoTextIsDoneWithNoOCRText(_ blank: String) throws {
    let store = try StoreFixtures.inMemoryStore(clock: clock)
    let id = try store.insert(StoreFixtures.image(bytes: 100)).clip.id

    try store.recordOCR(.read(blank), clipID: id)

    let clip = try #require(try store.clip(id: id))
    #expect(clip.ocrState == .done)
    #expect(clip.ocrText == nil)
  }

  @Test func aFailedReadIsNotTriedAgain() throws {
    let store = try StoreFixtures.inMemoryStore(clock: clock)
    let id = try store.insert(StoreFixtures.image(bytes: 100)).clip.id

    try store.recordOCR(.failed, clipID: id)

    let clip = try #require(try store.clip(id: id))
    #expect(clip.ocrState == .failed)
    #expect(clip.ocrText == nil)
    #expect(try store.nextClipAwaitingOCR() == nil)
  }

  @Test func aRepeatCopyKeepsTheOCRResult() throws {
    let store = try StoreFixtures.inMemoryStore(clock: clock)
    let id = try store.insert(StoreFixtures.image(bytes: 100)).clip.id
    try store.recordOCR(.read("kept"), clipID: id)

    clock.advance(seconds: 5)
    let again = try store.insert(StoreFixtures.image(bytes: 100))

    #expect(!again.isNew)
    #expect(again.clip.ocrState == .done)
    #expect(again.clip.ocrText == "kept")
    #expect(try store.nextClipAwaitingOCR() == nil)
  }

  /// `setOCRText` (S2) and `recordOCR` must agree: text set by hand ends the
  /// wait, or the worker reads the image again and overwrites it.
  @Test(arguments: ["seen in image", nil] as [String?])
  func settingOCRTextByHandEndsTheWaitForAnImage(_ text: String?) throws {
    let store = try StoreFixtures.inMemoryStore(clock: clock)
    let image = try store.insert(StoreFixtures.image(bytes: 100)).clip.id
    let plain = try store.insert(StoreFixtures.text("hello")).clip.id

    try store.setOCRText(text, clipID: image)
    try store.setOCRText(text, clipID: plain)

    #expect(try store.clip(id: image)?.ocrState == .done)
    #expect(try store.clip(id: image)?.ocrText == text)
    #expect(try store.clip(id: plain)?.ocrState == nil)
    #expect(try store.nextClipAwaitingOCR() == nil)
  }

  @Test func recordingOCRForAMissingClipThrows() throws {
    let store = try StoreFixtures.inMemoryStore(clock: clock)

    #expect(throws: ClipStoreError.clipNotFound(42)) {
      try store.recordOCR(.read("x"), clipID: 42)
    }
  }

  @Test func theScreenshotFlagIsStoredAndKeptOnARepeatCopy() throws {
    let store = try StoreFixtures.inMemoryStore(clock: clock)
    var screenshot = StoreFixtures.image(bytes: 100)
    screenshot.isScreenshot = true

    let stored = try store.insert(screenshot).clip
    let plain = try store.insert(StoreFixtures.image(bytes: 100, seed: 9)).clip
    var sameBytesNotFlagged = screenshot
    sameBytesNotFlagged.isScreenshot = false
    let repeated = try store.insert(sameBytesNotFlagged)

    #expect(stored.isScreenshot)
    #expect(!plain.isScreenshot)
    #expect(!repeated.isNew)
    #expect(repeated.clip.isScreenshot)
  }

  @Test func imagesStoredBeforeThisMigrationWaitForOCR() throws {
    let database = try DatabaseQueue()
    try StoreSchema.migrator.migrate(database, upTo: "v1")
    try database.write { db in
      try db.execute(
        sql: """
          INSERT INTO clips (content_hash, kind, text, ocr_text, copied_at) VALUES
            ('a', 'image', NULL, NULL, 1),
            ('b', 'image', NULL, 'already read', 2),
            ('c', 'text', 'hello', NULL, 3)
          """)
    }

    let store = try ClipStore(database: database, blobs: FakeBlobStore(), now: { clock.now })

    #expect(try store.clip(id: 1)?.ocrState == .pending)
    #expect(try store.clip(id: 2)?.ocrState == .done)
    #expect(try store.clip(id: 3)?.ocrState == nil)
    #expect(try store.clip(id: 1)?.isScreenshot == false)
  }
}
