import Foundation
import GRDB
import Testing
import os

@testable import ToteCore

/// S18: an image whose OCR failed for a reason that may pass (Vision's model
/// broke, or both tries ran past the time limit) is read once more at the
/// next helper launch, and only once. Before this, such a clip stayed
/// `failed` for good, so search never found its text (W2 open point). A new
/// `OCRWorker` on the same store stands for the next launch: the helper
/// makes one per launch.
@Suite(.timeLimit(.minutes(1))) struct OCRRetryAtLaunchTests {
  struct ModelBusy: Error {}

  let clock = ManualClock()
  let blobs = FakeBlobStore()

  private func store() throws -> ClipStore {
    try StoreFixtures.inMemoryStore(clock: clock, blobs: blobs)
  }

  private func image(_ data: Data, type: String = "public.png") -> NewClip {
    NewClip(
      items: [[.init(type: .init(type), data: data)]], kind: .image, text: nil, sourceApp: nil)
  }

  /// The next launch's worker.
  private func launch(_ store: ClipStore, _ recognizer: FakeRecognizer) -> OCRWorker {
    OCRWorker(store: store, recognizer: recognizer, sleep: neverTimesOut)
  }

  @Test func aModelErrorIsReadAgainAtTheNextLaunch() async throws {
    let store = try store()
    let id = try store.insert(image(Data([1]))).clip.id
    await launch(store, FakeRecognizer { _ in throw ModelBusy() }).drain()
    #expect(try store.clip(id: id)?.ocrState == .failed)

    let next = FakeRecognizer(text: "Invoice 48213")
    #expect(await launch(store, next).drain() == 1)

    #expect(next.images.count == 1)
    #expect(try store.clip(id: id)?.ocrState == .done)
    #expect(try store.clip(id: id)?.ocrText == "Invoice 48213")
  }

  @Test func theSameLaunchDoesNotReadAFailedClipAgain() async throws {
    let store = try store()
    try store.insert(image(Data([1])))
    let recognizer = FakeRecognizer { _ in throw ModelBusy() }
    let worker = launch(store, recognizer)

    await worker.drain()
    #expect(await worker.drain() == 0)

    #expect(recognizer.images.count == 2)  // the two tries of the first drain
  }

  @Test func aClipIsReadAgainOnlyOnce() async throws {
    let store = try store()
    let id = try store.insert(image(Data([1]))).clip.id
    let failing = FakeRecognizer { _ in throw ModelBusy() }

    await launch(store, failing).drain()
    await launch(store, failing).drain()
    let third = FakeRecognizer(text: "never")
    #expect(await launch(store, third).drain() == 0)

    #expect(failing.images.count == 4)  // two launches, two tries each
    #expect(third.images.isEmpty)
    #expect(try store.clip(id: id)?.ocrState == .failed)
  }

  @Test func bothTriesPastTheTimeLimitAreReadAgainAtTheNextLaunch() async throws {
    let store = try store()
    let id = try store.insert(image(Data([1]))).clip.id
    await OCRWorker(
      store: store, recognizer: FakeRecognizer(FakeRecognizer.hangs),
      sleep: { _ in }
    ).drain()
    #expect(try store.clip(id: id)?.ocrState == .failed)

    #expect(await launch(store, FakeRecognizer(text: "late")).drain() == 1)
    #expect(try store.clip(id: id)?.ocrText == "late")
  }

  /// These fail the same way on every launch; reading them again only
  /// costs time.
  @Test func failuresThatCannotPassAreNotReadAgain() async throws {
    let store = try store()
    let unreadable = try store.insert(image(Data([1]))).clip.id
    clock.advance(seconds: 1)
    let noImageType = try store.insert(image(Data([2]), type: "com.adobe.pdf")).clip.id
    clock.advance(seconds: 1)
    let tooLarge = try store.insert(image(Data(repeating: 3, count: 11))).clip.id
    await OCRWorker(
      store: store,
      recognizer: FakeRecognizer { _ in throw TextRecognitionError.unreadableImage },
      limits: .init(maxImageBytes: 10), sleep: neverTimesOut
    ).drain()

    let next = FakeRecognizer(text: "x")
    #expect(await launch(store, next).drain() == 0)

    #expect(next.images.isEmpty)
    for id in [unreadable, noImageType, tooLarge] {
      #expect(try store.clip(id: id)?.ocrState == .failed)
    }
  }

  /// Clips that failed before S18 may have failed for a reason that
  /// passes; the store cannot tell, so each gets its one more read.
  @Test func clipsThatFailedBeforeThisVersionGetOneMoreRead() async throws {
    let queue = try DatabaseQueue()
    try StoreSchema.migrator.migrate(queue, upTo: "v4-category-colors")
    try await queue.write { db in
      try db.execute(
        sql: """
          INSERT INTO clips (content_hash, kind, copied_at, ocr_state)
          VALUES ('a', 'image', 1, 'failed'), ('b', 'image', 2, 'done'), ('c', 'text', 3, NULL)
          """)
      try db.execute(
        sql: """
          INSERT INTO clip_types (clip_id, item, position, type, byte_count, data)
          VALUES (1, 0, 0, 'public.png', 1, X'01'), (2, 0, 0, 'public.png', 1, X'02')
          """)
    }
    let store = try ClipStore(database: queue, blobs: blobs, now: { clock.now })

    let next = FakeRecognizer(text: "found")
    #expect(await launch(store, next).drain() == 1)
    #expect(try store.clip(id: 1)?.ocrText == "found")
    #expect(try store.clip(id: 2)?.ocrState == .done)

    let after = FakeRecognizer(text: "x")
    #expect(await launch(store, after).drain() == 0)
  }
}
