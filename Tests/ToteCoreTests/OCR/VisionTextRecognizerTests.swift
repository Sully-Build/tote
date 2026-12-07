import Foundation
import Testing
import os

@testable import ToteCore

/// The real Vision adapter on bundled fixture images. Vision reads the
/// image file or bytes only; it never looks at the screen, so this needs no
/// permission.
///
/// Serialized: two Vision reads at once while the text model is still
/// loading failed now and then with an `e5rtError` (seen in about 1 gate
/// run in 5). Since W2 every read in the helper goes through the shared
/// `VisionGate`, so production never does this.
///
/// Reads that expect text go through `readUnlessVisionIsUnavailable`
/// (ENV-2): under load from other processes, Vision's text model can be
/// unavailable to this process (`e5rtError`); that is a known issue, not a
/// failure. Any other error or a wrong text still fails.
///
/// Time limit: a gate bug makes the gate test wait on a signal that never
/// fires. The first read in a process can take about 40 s (model load).
@Suite(.serialized, .timeLimit(.minutes(3))) struct VisionTextRecognizerTests {
  static func fixture(_ name: String) throws -> URL {
    try #require(Bundle.module.url(forResource: "Fixtures/\(name)", withExtension: "png"))
  }

  @Test func readsTheTextOfAFixtureImageFromItsFile() async throws {
    guard
      let text = try await readUnlessVisionIsUnavailable(
        VisionTextRecognizer(), .file(Self.fixture("ocr-two-lines")))
    else { return }

    #expect(text.contains("Invoice number 48213"))
    #expect(text.contains("Shipped to Lisbon"))
  }

  @Test func readsTheSameTextFromTheImageBytes() async throws {
    let data = try Data(contentsOf: Self.fixture("ocr-two-lines"))
    guard let text = try await readUnlessVisionIsUnavailable(VisionTextRecognizer(), .data(data))
    else { return }

    #expect(text == "Invoice number 48213\nShipped to Lisbon")
  }

  @Test func anImageWithNoTextGivesEmptyText() async throws {
    guard
      let text = try await readUnlessVisionIsUnavailable(
        VisionTextRecognizer(), .file(Self.fixture("ocr-blank")))
    else { return }

    #expect(text.isEmpty)
  }

  /// Bytes Vision cannot decode can never be read, so the worker must not
  /// try again (W2): they throw `unreadableImage`, not Vision's own error.
  @Test(arguments: [Data("not an image".utf8), Data()])
  func bytesThatAreNotAnImageThrowUnreadable(_ data: Data) async throws {
    await #expect(throws: TextRecognitionError.unreadableImage) {
      try await VisionTextRecognizer().recognizeText(in: .data(data))
    }
  }

  @Test func aMissingFileThrowsUnreadable() async throws {
    try await StoreFixtures.withTemporaryFolder { folder in
      let missing = folder.appendingPathComponent("gone.png")
      await #expect(throws: TextRecognitionError.unreadableImage) {
        try await VisionTextRecognizer().recognizeText(in: .file(missing))
      }
    }
  }

  /// Vision starts only when the gate is free, and a read cancelled while it
  /// waits never starts Vision at all (W2).
  @Test func aReadWaitsForTheGateAndACancelWhileWaitingNeverStartsVision() async throws {
    let url = try Self.fixture("ocr-two-lines")
    let queued = Signal()
    let gate = VisionGate(didQueue: { queued.fire() })
    let holding = Signal()
    let releaseGate = Signal()
    let holder = Task {
      try await gate.run {
        holding.fire()
        await releaseGate.wait()
      }
    }
    await holding.wait()
    let started = OSAllocatedUnfairLock(initialState: false)
    let recognizer = VisionTextRecognizer(
      gate: gate, beforePerform: { started.withLock { $0 = true } })

    let read = Task { try await recognizer.recognizeText(in: .file(url)) }
    await queued.wait()
    read.cancel()

    await #expect(throws: CancellationError.self) { try await read.value }
    #expect(started.withLock { $0 } == false)
    releaseGate.fire()
    try await holder.value
  }

  @Test func theDefaultRecognizerUsesTheSharedGate() {
    #expect(VisionTextRecognizer().gate === VisionGate.shared)
  }

  /// Cancelled once the read has started: Vision may still finish with all
  /// or part of the text, and that text must not come back as the result.
  @Test func aReadCancelledWhileVisionRunsThrows() async throws {
    let url = try Self.fixture("ocr-two-lines")
    let started = Signal()
    let release = DispatchSemaphore(value: 0)
    let recognizer = VisionTextRecognizer(
      gate: VisionGate(),
      beforePerform: {
        started.fire()
        release.wait()
      })
    let task = Task { try await recognizer.recognizeText(in: .file(url)) }

    await started.wait()
    task.cancel()
    release.signal()

    await #expect(throws: CancellationError.self) { try await task.value }
  }

  @Test func aCancelledReadThrowsInsteadOfReturningText() async throws {
    let url = try Self.fixture("ocr-two-lines")
    let task = Task { try await VisionTextRecognizer().recognizeText(in: .file(url)) }
    task.cancel()

    await #expect(throws: CancellationError.self) { try await task.value }
  }
}
