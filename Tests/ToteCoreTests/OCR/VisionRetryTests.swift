import Foundation
import Testing
import os

@testable import ToteCore

/// The helper the real Vision tests read through (ENV-2), on a fake
/// recognizer and a fake pause, so the rule never depends on Vision's state
/// or on real time.
@Suite struct VisionRetryTests {
  struct ModelBusy: Error {}

  /// Same type name and value shape as Vision's private error.
  enum CRImageReaderError: Error {
    case e5rtError(String, Int)
  }

  static let modelUnavailable = CRImageReaderError.e5rtError(
    "e5rt_execution_stream_operation_create_precompiled_compute_operation_with_options call failed",
    13)

  /// Fails with `error` for the first `failures` reads, then answers.
  private func recognizer(failing failures: Int, with error: any Error) -> FakeRecognizer {
    let calls = Counter()
    return FakeRecognizer { _ in
      if calls.next() <= failures { throw error }
      return "text"
    }
  }

  /// Records each pause instead of waiting.
  final class Pauses: Sendable {
    private let list = OSAllocatedUnfairLock<[Duration]>(initialState: [])
    var all: [Duration] { list.withLock { $0 } }
    @Sendable func pause(_ duration: Duration) async throws {
      list.withLock { $0.append(duration) }
    }
  }

  @Test func aModelErrorOnceIsTriedAgainAfterAPause() async throws {
    let fake = recognizer(failing: 1, with: Self.modelUnavailable)
    let pauses = Pauses()

    let text = try await readUnlessVisionIsUnavailable(fake, .data(Data([1])), pause: pauses.pause)

    #expect(text == "text")
    #expect(fake.images.count == 2)
    #expect(pauses.all == [.seconds(1)])
  }

  /// The model error twice is the environment, not Tote: a known issue,
  /// and the test skips its checks.
  @Test func aModelErrorTwiceIsAKnownIssue() async throws {
    let fake = recognizer(failing: 2, with: Self.modelUnavailable)
    let pauses = Pauses()

    let text = try await readUnlessVisionIsUnavailable(fake, .data(Data([1])), pause: pauses.pause)

    #expect(text == nil)
    #expect(fake.images.count == 2)
  }

  /// A real failure still fails the test.
  @Test func anyOtherErrorTwiceIsThrown() async throws {
    let fake = recognizer(failing: 2, with: ModelBusy())
    let pauses = Pauses()

    await #expect(throws: ModelBusy.self) {
      try await readUnlessVisionIsUnavailable(fake, .data(Data([1])), pause: pauses.pause)
    }
    #expect(fake.images.count == 2)
  }

  @Test func anUnreadableImageIsNotTriedAgain() async throws {
    let fake = recognizer(failing: 1, with: TextRecognitionError.unreadableImage)
    let pauses = Pauses()

    await #expect(throws: TextRecognitionError.unreadableImage) {
      try await readUnlessVisionIsUnavailable(fake, .data(Data([1])), pause: pauses.pause)
    }
    #expect(fake.images.count == 1)
    #expect(pauses.all.isEmpty)
  }

  @Test func aCancellationIsNotTriedAgain() async throws {
    let fake = recognizer(failing: 1, with: CancellationError())
    let pauses = Pauses()

    await #expect(throws: CancellationError.self) {
      try await readUnlessVisionIsUnavailable(fake, .data(Data([1])), pause: pauses.pause)
    }
    #expect(fake.images.count == 1)
    #expect(pauses.all.isEmpty)
  }

  @Test func onlyVisionsModelErrorCountsAsUnavailable() {
    #expect(isVisionModelUnavailable(Self.modelUnavailable))
    #expect(!isVisionModelUnavailable(ModelBusy()))
    #expect(!isVisionModelUnavailable(TextRecognitionError.unreadableImage))
    #expect(
      !isVisionModelUnavailable(NSError(domain: "com.apple.Vision", code: 9)))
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
