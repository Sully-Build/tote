import Foundation
import Testing

@testable import ToteCore

/// Pause (DESIGN.md decision 24) is checked by the watcher itself, right
/// after it marks the change handled: a copy made while paused is never
/// read, and resuming does not pick it up (S3 and S4 open points).
@MainActor @Suite struct ClipboardWatcherPauseTests {
  let pasteboard = FakePasteboard()
  let sink = RecordingSink()

  func makeWatcher(paused: Bool) -> ClipboardWatcher {
    var configuration = ClipboardWatcher.Configuration()
    configuration.paused = paused
    return ClipboardWatcher(
      pasteboard: pasteboard, frontmost: FakeFrontmostApp(), clock: FakeCaptureClock(),
      ticker: FakeTicker(), sink: sink, configuration: configuration)
  }

  @Test func aCopyMadeWhilePausedIsSkippedWithoutAnyRead() {
    let watcher = makeWatcher(paused: true)
    pasteboard.copy([(.plainText, Data(utf8: "while paused"))])

    #expect(watcher.poll() == .skipped(.paused))

    #expect(pasteboard.contentCalls == 0)
    // Not even the privacy state: a paused Tote asks macOS for nothing.
    #expect(pasteboard.accessBehaviorReads == 0)
    #expect(sink.skipped.map(\.reason) == [.paused])
    #expect(watcher.accessStatus().copiesNotSaved == 0)
  }

  @Test func resumingDoesNotCaptureTheCopyMadeWhilePaused() {
    let watcher = makeWatcher(paused: true)
    pasteboard.copy([(.plainText, Data(utf8: "while paused"))])
    watcher.poll()

    watcher.configuration.paused = false

    #expect(watcher.poll() == .unchanged)
    pasteboard.copy([(.plainText, Data(utf8: "after resume"))])
    guard case .captured(let copy) = watcher.poll() else {
      Issue.record("the copy after resume was not captured")
      return
    }
    #expect(copy.items.first?.data(for: .plainText) == Data(utf8: "after resume"))
  }

  /// Review round 1: a resume that arrives before the next 250 ms poll must
  /// not let that poll read the copy made while paused.
  @Test func resumingBeforeThePollDoesNotReadTheCopyMadeWhilePaused() {
    let watcher = makeWatcher(paused: true)
    pasteboard.copy([(.plainText, Data(utf8: "while paused"))])

    watcher.configuration.paused = false

    #expect(sink.skipped.map(\.reason) == [.paused])
    #expect(watcher.poll() == .unchanged)
    #expect(pasteboard.contentCalls == 0)
    #expect(pasteboard.accessBehaviorReads == 0)
    #expect(sink.captured.isEmpty)
  }

  @Test func resumingWithNoCopyWhilePausedReportsNothing() {
    let watcher = makeWatcher(paused: true)

    watcher.configuration.paused = false

    #expect(sink.skipped.isEmpty)
    pasteboard.copy([(.plainText, Data(utf8: "after resume"))])
    #expect(watcher.poll() != .unchanged)
    #expect(sink.captured.count == 1)
  }

  @Test func aQuietPollWhilePausedIsStillUnchanged() {
    let watcher = makeWatcher(paused: true)

    #expect(watcher.poll() == .unchanged)
    #expect(sink.skipped.isEmpty)
  }
}
