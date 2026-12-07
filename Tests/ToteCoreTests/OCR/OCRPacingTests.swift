import Foundation
import Testing
import os

@testable import ToteCore

/// Records every pause the worker asks for, and can run something during
/// it (a text capture) or end it by cancellation. Returns at once: no test
/// waits for real time.
final class FakePause: Sendable {
  private let durations = OSAllocatedUnfairLock(initialState: [Duration]())
  private let during: (@Sendable () async throws -> Void)?

  init(during: (@Sendable () async throws -> Void)? = nil) { self.during = during }

  var pauses: [Duration] { durations.withLock { $0 } }

  var wait: @Sendable (Duration) async throws -> Void {
    { [durations, during] duration in
      durations.withLock { $0.append(duration) }
      try await during?()
    }
  }
}

/// A recognizer that reads through a `VisionGate`, as the real one does,
/// and logs each read.
final class GatedRecognizer: TextRecognizer {
  let gate: VisionGate
  let log: OSAllocatedUnfairLock<[String]>

  init(gate: VisionGate, log: OSAllocatedUnfairLock<[String]>) {
    self.gate = gate
    self.log = log
  }

  func recognizeText(in image: OCRImage) async throws -> String {
    try await gate.run {
      log.withLock { $0.append("ocr") }
      return "text"
    }
  }
}

/// R14c: a pause between two Vision reads of one drain, so Vision's memory
/// falls back before the next read. It never slows a single read, never
/// holds Vision (a text capture goes first), and a cancel ends it.
@Suite(.timeLimit(.minutes(1))) struct OCRPacingTests {
  let clock = ManualClock()
  let blobs = FakeBlobStore()
  static let gap = Duration.seconds(2)

  private func store(images: Int) throws -> ClipStore {
    let store = try StoreFixtures.inMemoryStore(clock: clock, blobs: blobs)
    for index in 0..<images {
      clock.advance(seconds: 1)
      try store.insert(
        NewClip(
          items: [[.init(type: .init("public.png"), data: Data([UInt8(index), 1, 2]))]],
          kind: .image, text: nil, sourceApp: nil))
    }
    return store
  }

  /// (images waiting, pauses): one between each two reads, none before the
  /// first and none after the last.
  @Test(arguments: [(0, 0), (1, 0), (2, 1), (5, 4)])
  func aPauseFallsBetweenTwoReads(images: Int, pauses: Int) async throws {
    let pause = FakePause()
    let recognizer = FakeRecognizer(text: "x")
    let worker = OCRWorker(
      store: try store(images: images), recognizer: recognizer,
      pacing: OCRPacing(gap: Self.gap), pause: pause.wait, sleep: neverTimesOut)

    let read = await worker.drain()

    #expect(read == images)
    #expect(recognizer.images.count == images)
    #expect(pause.pauses == Array(repeating: Self.gap, count: pauses))
  }

  /// Memory is given back after each pause, before the next read, and once
  /// at the end of the drain (R14b).
  @Test func memoryIsGivenBackAfterEachPause() async throws {
    let relief = FakeMemoryRelief()
    let worker = OCRWorker(
      store: try store(images: 3), recognizer: FakeRecognizer(text: "x"), relief: relief,
      pacing: OCRPacing(gap: Self.gap), pause: FakePause().wait, sleep: neverTimesOut)

    await worker.drain()

    #expect(relief.calls == 2 + 1)
  }

  @Test func noPacingNoPause() async throws {
    let pause = FakePause()
    let worker = OCRWorker(
      store: try store(images: 4), recognizer: FakeRecognizer(text: "x"), pacing: .none,
      pause: pause.wait, sleep: neverTimesOut)

    #expect(await worker.drain() == 4)
    #expect(pause.pauses.isEmpty)
  }

  /// Clips that never reach Vision (no image type) cost no memory to wait
  /// for, so they are not paced.
  @Test func clipsVisionNeverReadsAreNotPaced() async throws {
    let store = try StoreFixtures.inMemoryStore(clock: clock, blobs: blobs)
    for index in 0..<3 {
      try store.insert(
        NewClip(
          items: [[.init(type: .init("com.adobe.pdf"), data: Data([UInt8(index)]))]],
          kind: .image, text: nil, sourceApp: nil))
    }
    let pause = FakePause()
    let recognizer = FakeRecognizer(text: "x")
    let worker = OCRWorker(
      store: store, recognizer: recognizer, pacing: OCRPacing(gap: Self.gap),
      pause: pause.wait, sleep: neverTimesOut)

    #expect(await worker.drain() == 3)
    #expect(recognizer.images.isEmpty)
    #expect(pause.pauses.isEmpty)
  }

  /// The worker holds no Vision during a pause: a text capture that comes
  /// then runs at once, before the next OCR read. If the pause held the
  /// gate, the capture would wait forever (the suite's hang limit).
  @Test func aTextCaptureDuringThePauseGoesFirst() async throws {
    let gate = VisionGate()
    let log = OSAllocatedUnfairLock(initialState: [String]())
    let pause = FakePause(during: {
      try await gate.run { log.withLock { $0.append("capture") } }
    })
    let worker = OCRWorker(
      store: try store(images: 2), recognizer: GatedRecognizer(gate: gate, log: log),
      pacing: OCRPacing(gap: Self.gap), pause: pause.wait, sleep: neverTimesOut)

    #expect(await worker.drain() == 2)
    #expect(log.withLock { $0 } == ["ocr", "capture", "ocr"])
  }

  /// A cancel during the pause ends the drain; the next clip stays waiting
  /// for the next drain.
  @Test func aCancelDuringThePauseStopsTheDrain() async throws {
    let store = try store(images: 2)
    let pause = FakePause(during: { throw CancellationError() })
    let worker = OCRWorker(
      store: store, recognizer: FakeRecognizer(text: "x"), pacing: OCRPacing(gap: Self.gap),
      pause: pause.wait, sleep: neverTimesOut)

    #expect(await worker.drain() == 1)
    #expect(try store.nextClipAwaitingOCR() != nil)
  }

  /// The helper's worker paces its reads.
  @Test func theHelpersWorkerPacesItsReads() throws {
    let worker = OCRWorker.live(store: try store(images: 0), hold: nil)
    #expect(worker.pacing == .betweenReads)
    #expect(OCRPacing.betweenReads.gap > .zero)
  }
}
