import Foundation
import Testing
import os

@testable import ToteCore

/// The test helper the real Vision tests read through (ENV-2): one more try
/// for an error that may pass, the same rule as `OCRWorker`. Checked here on
/// a fake recognizer, so the rule itself never depends on Vision's mood.
@Suite struct VisionRetryTests {
  struct ModelBusy: Error {}

  /// Fails with `error` for the first `failures` reads, then answers.
  private func recognizer(failing failures: Int, with error: any Error) -> FakeRecognizer {
    let calls = Counter()
    return FakeRecognizer { _ in
      if calls.next() <= failures { throw error }
      return "text"
    }
  }

  @Test func aTransientErrorIsTriedOnceMore() async throws {
    let fake = recognizer(failing: 1, with: ModelBusy())

    #expect(try await readWithOneRetry(fake, .data(Data([1]))) == "text")
    #expect(fake.images.count == 2)
  }

  /// A real failure still fails the test: two errors in a row throw.
  @Test func aSecondErrorFails() async throws {
    let fake = recognizer(failing: 2, with: ModelBusy())

    await #expect(throws: ModelBusy.self) { try await readWithOneRetry(fake, .data(Data([1]))) }
    #expect(fake.images.count == 2)
  }

  @Test func anUnreadableImageIsNotTriedAgain() async throws {
    let fake = recognizer(failing: 1, with: TextRecognitionError.unreadableImage)

    await #expect(throws: TextRecognitionError.unreadableImage) {
      try await readWithOneRetry(fake, .data(Data([1])))
    }
    #expect(fake.images.count == 1)
  }

  @Test func aCancellationIsNotTriedAgain() async throws {
    let fake = recognizer(failing: 1, with: CancellationError())

    await #expect(throws: CancellationError.self) {
      try await readWithOneRetry(fake, .data(Data([1])))
    }
    #expect(fake.images.count == 1)
  }
}

/// Counts calls across tasks.
final class Counter: Sendable {
  private let value = OSAllocatedUnfairLock(initialState: 0)

  func next() -> Int {
    value.withLock { count in
      count += 1
      return count
    }
  }
}
