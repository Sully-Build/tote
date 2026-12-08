import Foundation
import Testing

@testable import ToteCore

/// The production timer of the file picture time limit (B3), which every
/// other file picture test replaces with `ManualTimer`. Swift 6.2.3 debug
/// builds aborted the test process in `swift_task_dealloc` ("freed pointer
/// was not the last allocation") when a `Task.sleep` wrapped in a closure
/// value was cancelled inside the race (R8 development, 2026-12-07 13:11;
/// W2 saw the same in `OCRWorker`). These tests run the real timer through
/// all three ways a race ends, a few rounds each; `TimerShapeTests` keeps
/// the shape out. No result here depends on the machine's speed: a limit
/// of an hour cannot run out first, and a fake that never answers can only
/// time out. Rounds are few because each one hops to the main actor, which
/// a full parallel run under load keeps busy (200 rounds passed the hang
/// limit at a load average of 130). A round that fails ends the test, so a
/// cancel by the hang limit gives one issue, not one per round.
@MainActor @Suite(.timeLimit(.minutes(1))) struct FilePicturesRealTimerTests {
  typealias F = FilePictureFixtures

  static let rounds = 20
  let maker = FakeFilePictureMaker()

  /// The picture wins; the real timer is cancelled mid-sleep.
  @Test func theRealTimerIsCancelledWhenThePictureWins() async {
    maker.set(F.report, F.stamp(), picture: F.photo)
    let pictures = FilePictures(maker: maker, timeLimit: .seconds(3600))
    for round in 1...Self.rounds {
      let outcome = await pictures.load(F.report, size: .preview, clipID: 1)
      #expect(outcome == .picture(F.photo))
      #expect(maker.pictureCalls.count == round)
      if outcome != .picture(F.photo) { return }
    }
  }

  /// The real timer runs out; the read that never answers is cancelled.
  @Test func theRealTimerEndsAReadThatNeverAnswers() async {
    maker.holdLookups(.untilCancelled)
    let pictures = FilePictures(maker: maker, timeLimit: .milliseconds(1))
    for round in 1...Self.rounds {
      let outcome = await pictures.load(F.report, size: .card, clipID: 1)
      #expect(outcome == .timedOut)
      if outcome != .timedOut { return }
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
      let outcome = await task.value
      #expect(outcome == nil)
      if outcome != nil { return }
    }
  }
}

/// B3: the shipped code never wraps `Task.sleep` in a closure value (a
/// stored closure, a `static let`, or an initializer's default). That
/// shape aborted the debug test process (R8 on 2026-12-07 13:11, W2
/// before it): the timer task called the closure, the sleep was
/// cancelled, and the task's allocations were freed out of order. Whether
/// it crashes depends on code generation (the same closure ran clean in a
/// later tree), so passing runs cannot prove it safe; only its absence
/// can. A real timer calls `Task.sleep` directly where it waits; tests
/// pass their own timer.
@Suite struct TimerShapeTests {
  @Test func noShippedCodeWrapsTaskSleepInAClosureValue() throws {
    let root = URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
      .deletingLastPathComponent()
    // `= {` and then, before the closure's first brace, a `Task.sleep`.
    let shape = try Regex(#"=\s*\{[^{}]*Task\.sleep"#)
    var checked = 0
    for target in ["ToteCore", "ToteUI", "ToteHelper"] {
      let folder = root.appendingPathComponent("Sources/\(target)")
      let files = try #require(
        FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil))
      for case let file as URL in files where file.pathExtension == "swift" {
        let text = try String(contentsOf: file, encoding: .utf8)
        checked += 1
        #expect(
          !text.contains(shape),
          "\(file.lastPathComponent) wraps Task.sleep in a closure value")
      }
    }
    #expect(checked > 50)
  }
}
