import Foundation
import Testing

@testable import ToteCore

// Pasteboard privacy (BUILD_PLAN.md S17, RESEARCH.md section 6). No macOS
// enforces it today, so every real Mac reports `.alwaysAllow`; these tests
// drive each other state through the fake pasteboard.

@Suite struct PasteboardAccessMappingTests {
  @Test(arguments: [
    (PasteboardAccessBehavior.alwaysAllow, PasteboardAccess.allowed),
    (.default, .needsAccess),
    (.ask, .needsAccess),
    (.alwaysDeny, .denied),
  ])
  func eachBehaviorMapsToOneAccessState(
    behavior: PasteboardAccessBehavior, access: PasteboardAccess
  ) {
    #expect(PasteboardAccess(behavior) == access)
  }
}

@MainActor @Suite struct ClipboardWatcherAccessTests {
  let pasteboard = FakePasteboard()
  let frontmost = FakeFrontmostApp(SourceApp(bundleID: "com.apple.Notes", name: "Notes"))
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

  // MARK: on each change

  @Test func alwaysAllowReadsTheCopyNormally() {
    let watcher = makeWatcher()
    pasteboard.behavior = .alwaysAllow
    pasteboard.copy([(.plainText, Data(utf8: "hello"))])

    guard case .captured = watcher.poll() else {
      Issue.record("expected a capture")
      return
    }
    #expect(sink.captured.count == 1)
    #expect(watcher.accessStatus() == PasteboardAccessStatus(access: .allowed, copiesNotSaved: 0))
  }

  @Test(arguments: [
    (PasteboardAccessBehavior.default, PasteboardAccess.needsAccess),
    (.ask, .needsAccess),
    (.alwaysDeny, .denied),
  ])
  func aCopyThatMacOSWouldNotAllowIsNotReadAtAll(
    behavior: PasteboardAccessBehavior, access: PasteboardAccess
  ) {
    let watcher = makeWatcher()
    pasteboard.behavior = behavior
    pasteboard.copy([(.plainText, Data(utf8: "secret"))])

    #expect(watcher.poll() == .skipped(.accessNotAllowed(access)))
    // Not even the type list: with enforcement on, a background read would
    // show an alert (or block about 60 s) for every copy.
    #expect(pasteboard.contentCalls == 0)
    #expect(sink.captured.isEmpty)
    #expect(sink.skipped.map(\.reason) == [.accessNotAllowed(access)])
    #expect(sink.skipped.map(\.changeCount) == [1])
    #expect(watcher.accessStatus() == PasteboardAccessStatus(access: access, copiesNotSaved: 1))
  }

  @Test(arguments: [PasteboardAccessBehavior.default, .ask, .alwaysDeny])
  func everyChangeThatIsNotReadIsCountedOnce(behavior: PasteboardAccessBehavior) {
    let watcher = makeWatcher()
    pasteboard.behavior = behavior

    for text in ["a", "b", "c"] {
      pasteboard.copy([(.plainText, Data(utf8: text))])
      watcher.poll()
      // A change is handled once: polling again neither reads nor counts it.
      #expect(watcher.poll() == .unchanged)
    }

    #expect(watcher.accessStatus().copiesNotSaved == 3)
    #expect(pasteboard.contentCalls == 0)
  }

  @Test func accessIsReadOncePerChangeAndNotOnQuietPolls() {
    let watcher = makeWatcher()
    for _ in 0..<5 { watcher.poll() }
    #expect(pasteboard.accessBehaviorReads == 0)

    pasteboard.copy([(.plainText, Data(utf8: "a"))])
    watcher.poll()
    watcher.poll()

    #expect(pasteboard.accessBehaviorReads == 1)
  }

  @Test func onceAllowedTheNextCopyIsReadAndTheMissedOneIsNot() {
    let watcher = makeWatcher()
    pasteboard.behavior = .alwaysDeny
    pasteboard.copy([(.plainText, Data(utf8: "missed"))])
    watcher.poll()

    pasteboard.behavior = .alwaysAllow
    #expect(watcher.poll() == .unchanged)
    pasteboard.copy([(.plainText, Data(utf8: "next"))])
    watcher.poll()

    #expect(sink.captured.map { $0.items[0].data(for: .plainText) } == [Data(utf8: "next")])
    // The count is what was lost; it stays after access comes back.
    #expect(watcher.accessStatus() == PasteboardAccessStatus(access: .allowed, copiesNotSaved: 1))
  }

  @Test func theStatusReadsAccessNowNotAtTheLastCopy() {
    let watcher = makeWatcher()
    pasteboard.behavior = .default
    pasteboard.copy([(.plainText, Data(utf8: "a"))])
    watcher.poll()

    // The user picks Always Allow in System Settings; no copy yet.
    pasteboard.behavior = .alwaysAllow

    #expect(watcher.accessStatus() == PasteboardAccessStatus(access: .allowed, copiesNotSaved: 1))
    #expect(pasteboard.contentCalls == 0)
  }

  @Test func whatWasOnThePasteboardBeforeTheWatcherIsNotCounted() {
    pasteboard.behavior = .alwaysDeny
    pasteboard.copy([(.plainText, Data(utf8: "old"))])
    let watcher = makeWatcher()

    #expect(watcher.poll() == .unchanged)
    #expect(watcher.accessStatus().copiesNotSaved == 0)
  }
}
