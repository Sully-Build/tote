import Foundation
import Testing
import os

@testable import ToteCore

/// A recognizer whose answer each test sets. It records every image it is
/// asked to read, so a test can prove an image was never read.
final class FakeRecognizer: TextRecognizer {
  typealias Behaviour = @Sendable (OCRImage) async throws -> String

  private let state: OSAllocatedUnfairLock<(images: [OCRImage], cancelled: Int)> =
    OSAllocatedUnfairLock(initialState: ([], 0))
  private let behaviour: Behaviour

  init(_ behaviour: @escaping Behaviour) { self.behaviour = behaviour }

  /// Answers every image with the same text.
  convenience init(text: String) { self.init { _ in text } }

  var images: [OCRImage] { state.withLock { $0.images } }
  var cancelledReads: Int { state.withLock { $0.cancelled } }

  func recognizeText(in image: OCRImage) async throws -> String {
    state.withLock { $0.images.append(image) }
    do {
      return try await behaviour(image)
    } catch is CancellationError {
      state.withLock { $0.cancelled += 1 }
      throw CancellationError()
    }
  }

  /// Waits until the task is cancelled, like a Vision read that never ends.
  static let hangs: Behaviour = { _ in
    try await Task.sleep(for: .seconds(3600))
    return "never"
  }
}

/// A one-shot signal a test awaits, so no test polls or sleeps.
final class Signal: Sendable {
  private let stream: AsyncStream<Void>
  private let continuation: AsyncStream<Void>.Continuation

  init() { (stream, continuation) = AsyncStream.makeStream() }

  func fire() { continuation.yield() }

  func wait() async {
    for await _ in stream { return }
  }
}

/// The time limit never runs out, so the recognizer always answers first.
let neverTimesOut: @Sendable (Duration) async throws -> Void = { _ in
  try await Task.sleep(for: .seconds(3600))
}

/// A worker bug can leave a test waiting on a signal that never fires; the
/// time limit turns that into a failure instead of a stuck gate.
@Suite(.timeLimit(.minutes(1))) struct OCRWorkerTests {
  let clock = ManualClock()
  let blobs = FakeBlobStore()

  private func store() throws -> ClipStore {
    try StoreFixtures.inMemoryStore(clock: clock, blobs: blobs)
  }

  private func image(_ type: String, _ data: Data) -> NewClip {
    NewClip(
      items: [[.init(type: .init(type), data: data)]], kind: .image, text: nil, sourceApp: nil)
  }

  private func worker(
    _ store: ClipStore, _ recognizer: FakeRecognizer,
    limits: OCRWorker.Limits = .init(),
    sleep: @escaping @Sendable (Duration) async throws -> Void = neverTimesOut
  ) -> OCRWorker {
    OCRWorker(store: store, recognizer: recognizer, limits: limits, sleep: sleep)
  }

  @Test func readsEveryWaitingImageNewestFirstAndStoresTheText() async throws {
    let store = try store()
    let small = Data([1, 2, 3])
    let older = try store.insert(image("public.png", small)).clip.id
    clock.advance(seconds: 1)
    let big = Data(repeating: 7, count: ClipStore.inlineLimit + 1)
    let newer = try store.insert(image("public.jpeg", big)).clip.id
    let recognizer = FakeRecognizer { image in image == .data(small) ? "small one" : "big one" }

    let count = await worker(store, recognizer).drain()

    #expect(count == 2)
    #expect(
      recognizer.images == [
        .file(blobs.url(for: ContentHash.of(big))), .data(small),
      ])
    #expect(try store.clip(id: newer)?.ocrText == "big one")
    #expect(try store.clip(id: older)?.ocrText == "small one")
    #expect(try store.nextClipAwaitingOCR() == nil)
  }

  @Test func textClipsAreNeverRead() async throws {
    let store = try store()
    try store.insert(StoreFixtures.text("plain text"))
    let recognizer = FakeRecognizer(text: "x")

    #expect(await worker(store, recognizer).drain() == 0)
    #expect(recognizer.images.isEmpty)
  }

  @Test func anImageClipWithNoImageTypeFailsWithoutARead() async throws {
    let store = try store()
    let id = try store.insert(image("com.adobe.pdf", Data([1]))).clip.id
    let recognizer = FakeRecognizer(text: "x")

    await worker(store, recognizer).drain()

    #expect(recognizer.images.isEmpty)
    #expect(try store.clip(id: id)?.ocrState == .failed)
  }

  @Test func anImageOverTheSizeLimitFailsWithoutARead() async throws {
    let store = try store()
    let id = try store.insert(image("public.png", Data(repeating: 1, count: 11))).clip.id
    let atLimit = try store.insert(image("public.png", Data(repeating: 2, count: 10))).clip.id
    let recognizer = FakeRecognizer(text: "fits")

    await worker(store, recognizer, limits: .init(maxImageBytes: 10)).drain()

    #expect(recognizer.images == [.data(Data(repeating: 2, count: 10))])
    #expect(try store.clip(id: id)?.ocrState == .failed)
    #expect(try store.clip(id: atLimit)?.ocrText == "fits")
  }

  @Test func aReadThatThrowsFailsThatClipAndTheNextIsStillRead() async throws {
    struct Unreadable: Error {}
    let store = try store()
    let bad = try store.insert(image("public.png", Data([0]))).clip.id
    clock.advance(seconds: 1)
    let good = try store.insert(image("public.png", Data([1]))).clip.id
    let recognizer = FakeRecognizer { image in
      if image == .data(Data([0])) { throw Unreadable() }
      return "good"
    }

    #expect(await worker(store, recognizer).drain() == 2)
    #expect(try store.clip(id: bad)?.ocrState == .failed)
    #expect(try store.clip(id: good)?.ocrText == "good")
  }

  @Test func aReadOverTheTimeLimitTwiceIsCancelledAndFails() async throws {
    let store = try store()
    let id = try store.insert(image("public.png", Data([1]))).clip.id
    let recognizer = FakeRecognizer(FakeRecognizer.hangs)
    let limits = OCRWorker.Limits(timeLimit: .seconds(30))
    let asked = OSAllocatedUnfairLock<[Duration]>(initialState: [])

    await worker(store, recognizer, limits: limits) { duration in
      asked.withLock { $0.append(duration) }
    }.drain()

    // Two tries (W2), each with its own limit, then the clip fails.
    #expect(asked.withLock { $0 } == [.seconds(30), .seconds(30)])
    #expect(recognizer.cancelledReads == 2)
    #expect(try store.clip(id: id)?.ocrState == .failed)
  }

  @Test func cancellingTheDrainLeavesTheClipWaiting() async throws {
    let store = try store()
    let id = try store.insert(image("public.png", Data([1]))).clip.id
    let started = Signal()
    let recognizer = FakeRecognizer { image in
      started.fire()
      return try await FakeRecognizer.hangs(image)
    }
    let worker = worker(store, recognizer)

    let drain = Task { await worker.drain() }
    await started.wait()
    drain.cancel()

    #expect(await drain.value == 0)
    #expect(try store.clip(id: id)?.ocrState == .pending)
  }

  @Test func aClipDeletedDuringItsReadIsSkippedAndTheNextIsRead() async throws {
    let store = try store()
    let survivor = try store.insert(image("public.png", Data([1]))).clip.id
    clock.advance(seconds: 1)
    let deleted = try store.insert(image("public.png", Data([2]))).clip.id
    let recognizer = FakeRecognizer { image in
      if image == .data(Data([2])) { try store.deleteClip(id: deleted) }
      return "text"
    }

    #expect(await worker(store, recognizer).drain() == 1)
    #expect(try store.clip(id: survivor)?.ocrText == "text")
  }

  @Test func aSecondDrainWhileOneRunsReadsNothingTwice() async throws {
    let store = try store()
    let id = try store.insert(image("public.png", Data([1]))).clip.id
    let started = Signal()
    let release = Signal()
    let calls = OSAllocatedUnfairLock(initialState: 0)
    let recognizer = FakeRecognizer { _ in
      // Only the first read waits, so a second read (the bug) ends at once
      // and fails the test instead of hanging it.
      let call = calls.withLock { count in
        count += 1
        return count
      }
      guard call == 1 else { return "twice" }
      started.fire()
      await release.wait()
      return "once"
    }
    let worker = worker(store, recognizer)

    let first = Task { await worker.drain() }
    await started.wait()
    let second = await worker.drain()
    release.fire()

    #expect(second == 0)
    #expect(await first.value == 1)
    #expect(recognizer.images.count == 1)
    #expect(try store.clip(id: id)?.ocrText == "once")
  }

  @Test func anImageCopiedDuringADrainIsReadInTheSameDrain() async throws {
    let store = try store()
    try store.insert(image("public.png", Data([1])))
    let recognizer = FakeRecognizer { image in
      if image == .data(Data([1])) {
        _ = try store.insert(self.image("public.png", Data([2])))
      }
      return "text"
    }

    #expect(await worker(store, recognizer).drain() == 2)
  }

  // MARK: one more try (W2)

  /// A Vision error such as the `e5rtError` seen while the model loads may
  /// pass, so the clip gets one more read before it fails for good.
  @Test func aFailedReadIsTriedOnceMoreAndItsTextStored() async throws {
    struct ModelBusy: Error {}
    let store = try store()
    let id = try store.insert(image("public.png", Data([1]))).clip.id
    let calls = OSAllocatedUnfairLock(initialState: 0)
    let recognizer = FakeRecognizer { _ in
      let call = calls.withLock { count in
        count += 1
        return count
      }
      if call == 1 { throw ModelBusy() }
      return "second try"
    }

    #expect(await worker(store, recognizer).drain() == 1)
    #expect(recognizer.images.count == 2)
    #expect(try store.clip(id: id)?.ocrText == "second try")
  }

  @Test func twoFailedReadsFailTheClipWithNoThirdRead() async throws {
    struct ModelBusy: Error {}
    let store = try store()
    let id = try store.insert(image("public.png", Data([1]))).clip.id
    let recognizer = FakeRecognizer { _ in throw ModelBusy() }

    await worker(store, recognizer).drain()

    #expect(recognizer.images.count == 2)
    #expect(try store.clip(id: id)?.ocrState == .failed)
  }

  /// An image Vision cannot decode will never read; a second try only costs
  /// time.
  @Test func anUnreadableImageFailsWithNoSecondRead() async throws {
    let store = try store()
    let id = try store.insert(image("public.png", Data([1]))).clip.id
    let recognizer = FakeRecognizer { _ in throw TextRecognitionError.unreadableImage }

    await worker(store, recognizer).drain()

    #expect(recognizer.images.count == 1)
    #expect(try store.clip(id: id)?.ocrState == .failed)
  }

  /// The first Vision read in a process can take over 30 s while the text
  /// model loads (37.7 s measured on a busy machine, then 0.1 s). The
  /// cancelled first read waits for the load to end, so the second read
  /// runs warm.
  @Test func aReadOverTheTimeLimitIsTriedOnceMore() async throws {
    let store = try store()
    let id = try store.insert(image("public.png", Data([1]))).clip.id
    let reads = OSAllocatedUnfairLock(initialState: 0)
    let recognizer = FakeRecognizer { image in
      let read = reads.withLock { count in
        count += 1
        return count
      }
      if read == 1 { return try await FakeRecognizer.hangs(image) }
      return "warm"
    }
    let sleeps = OSAllocatedUnfairLock(initialState: 0)
    let sleep: @Sendable (Duration) async throws -> Void = { duration in
      let call = sleeps.withLock { count in
        count += 1
        return count
      }
      if call > 1 { try await neverTimesOut(duration) }
    }

    #expect(await worker(store, recognizer, sleep: sleep).drain() == 1)
    #expect(recognizer.cancelledReads == 1)
    #expect(try store.clip(id: id)?.ocrText == "warm")
  }

  /// Production passes no `sleep`: the read wins and the real time-limit
  /// sleep is cancelled. With the old default closure this crashed the
  /// process on Swift 6.2.3 (W2), and no test used the real clock.
  @Test func theRealTimeLimitIsCancelledCleanlyWhenTheReadWins() async throws {
    let store = try store()
    let id = try store.insert(image("public.png", Data([1]))).clip.id

    let worker = OCRWorker(store: store, recognizer: FakeRecognizer(text: "fast"))
    #expect(await worker.drain() == 1)
    #expect(try store.clip(id: id)?.ocrText == "fast")
  }

  /// The real clock when the time limit wins (review round 1): both tries
  /// are cancelled at the limit and the clip fails.
  @Test func theRealTimeLimitCancelsAHangingReadTwiceAndFails() async throws {
    let store = try store()
    let id = try store.insert(image("public.png", Data([1]))).clip.id
    let recognizer = FakeRecognizer(FakeRecognizer.hangs)

    let worker = OCRWorker(
      store: store, recognizer: recognizer, limits: .init(timeLimit: .milliseconds(50)))
    #expect(await worker.drain() == 1)
    #expect(recognizer.cancelledReads == 2)
    #expect(try store.clip(id: id)?.ocrState == .failed)
  }
}
