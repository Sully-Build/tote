import Foundation
import Testing

@testable import ToteCore

private let notes = SourceApp(bundleID: "com.apple.Notes", name: "Notes")

@MainActor @Suite struct ClipboardWatcherTests {
  let pasteboard = FakePasteboard()
  let frontmost = FakeFrontmostApp(notes)
  let clock = FakeCaptureClock()
  let ticker = FakeTicker()
  let sink = RecordingSink()

  func makeWatcher(
    configuration: ClipboardWatcher.Configuration = .init()
  ) -> ClipboardWatcher {
    ClipboardWatcher(
      pasteboard: pasteboard, frontmost: frontmost, clock: clock, ticker: ticker, sink: sink,
      configuration: configuration)
  }

  @Test func oneCopyIsOneCapture() {
    let watcher = makeWatcher()
    pasteboard.copy([(.plainText, Data(utf8: "hello"))])

    let outcome = watcher.poll()

    let expected = CapturedCopy(
      changeCount: 1, capturedAt: clock.date, sourceApp: notes,
      items: [.init(representations: [.init(type: .plainText, data: Data(utf8: "hello"))])])
    #expect(outcome == .captured(expected))
    #expect(sink.captured == [expected])
    #expect(watcher.poll() == .unchanged)
    #expect(sink.captured.count == 1)
  }

  @Test func noChangeMeansNoRead() {
    let watcher = makeWatcher()
    pasteboard.copy([(.plainText, Data(utf8: "hello"))])
    watcher.poll()
    let callsAfterCapture = pasteboard.contentCalls

    for _ in 0..<5 { #expect(watcher.poll() == .unchanged) }

    #expect(pasteboard.contentCalls == callsAfterCapture)
    #expect(sink.captured.count == 1)
  }

  @Test func whatWasOnThePasteboardBeforeTheWatcherIsNotCaptured() {
    pasteboard.copy([(.plainText, Data(utf8: "old"))])
    let watcher = makeWatcher()

    #expect(watcher.poll() == .unchanged)
    #expect(pasteboard.contentCalls == 0)
  }

  @Test func startPollsEvery250MillisecondsUntilStopped() {
    let watcher = makeWatcher()
    watcher.start()
    #expect(ticker.activeIntervals == [.milliseconds(250)])

    pasteboard.copy([(.plainText, Data(utf8: "a"))])
    ticker.fire()
    #expect(sink.captured.count == 1)

    watcher.stop()
    #expect(ticker.activeIntervals == [])
    pasteboard.copy([(.plainText, Data(utf8: "b"))])
    ticker.fire()
    #expect(sink.captured.count == 1)
  }

  @Test func startingTwiceKeepsOneTimer() {
    let watcher = makeWatcher()
    watcher.start()
    watcher.start()
    #expect(ticker.activeIntervals == [.milliseconds(250)])
  }

  @Test func copiesMadeWhileStoppedAreNotCapturedOnRestart() {
    let watcher = makeWatcher()
    watcher.start()
    watcher.stop()
    pasteboard.copy([(.plainText, Data(utf8: "while stopped"))])
    watcher.start()

    ticker.fire()

    #expect(sink.captured.isEmpty)
    #expect(pasteboard.contentCalls == 0)
  }
}
