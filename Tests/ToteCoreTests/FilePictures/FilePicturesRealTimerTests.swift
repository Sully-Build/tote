import Foundation
import Testing

@testable import ToteCore

/// The production timer of the file picture time limit (B3), which every
/// other file picture test replaces with `ManualTimer`. Swift 6.2.3 debug
/// builds aborted the test process in `swift_task_dealloc` ("freed pointer
/// was not the last allocation") when a `Task.sleep` wrapped in a closure
/// value was cancelled inside the race (R8 development, 2026-12-07 13:11;
/// W2 saw the same in `OCRWorker`). These tests run the real timer through
/// all three ways a race ends, many times, so that shape cannot come back
/// unseen. No result here depends on the machine's speed: a limit of an
/// hour cannot run out first, and a fake that never answers can only time
/// out.
@MainActor @Suite(.timeLimit(.minutes(1))) struct FilePicturesRealTimerTests {
  typealias F = FilePictureFixtures

  static let rounds = 200
  let maker = FakeFilePictureMaker()

  /// The picture wins; the real timer is cancelled mid-sleep.
  @Test func theRealTimerIsCancelledWhenThePictureWins() async {
    maker.set(F.report, F.stamp(), picture: F.photo)
    let pictures = FilePictures(maker: maker, timeLimit: .seconds(3600))
    for round in 1...Self.rounds {
      #expect(await pictures.load(F.report, size: .preview, clipID: 1) == .picture(F.photo))
      #expect(maker.pictureCalls.count == round)
    }
  }

  /// The real timer runs out; the read that never answers is cancelled.
  @Test func theRealTimerEndsAReadThatNeverAnswers() async {
    maker.holdLookups(.untilCancelled)
    let pictures = FilePictures(maker: maker, timeLimit: .milliseconds(1))
    for round in 1...Self.rounds {
      #expect(await pictures.load(F.report, size: .card, clipID: 1) == .timedOut)
      await maker.cancelled.wait(until: round)
      #expect(maker.cancels == round)
    }
  }

  /// The caller is cancelled while the real timer sleeps: both sides stop.
  @Test func cancellingTheCallerStopsTheRealTimer() async {
    maker.holdLookups(.untilCancelled)
    let pictures = FilePictures(maker: maker, timeLimit: .seconds(3600))
    for round in 1...Self.rounds {
      let task = Task { await pictures.load(F.report, size: .card, clipID: 1) }
      await maker.held.wait(until: round)
      task.cancel()
      await maker.cancelled.wait(until: round)
      #expect(await task.value == nil)
    }
  }
}
