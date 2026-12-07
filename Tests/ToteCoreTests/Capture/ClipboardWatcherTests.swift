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
}
