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

  // MARK: the request intent (one read on a user click)

  @Test func anUnlistedAppMakesOneReadSoItAppearsInSystemSettings() {
    let watcher = makeWatcher()
    pasteboard.behavior = .default
    pasteboard.copy([(.plainText, Data(utf8: "a")), (.html, Data(utf8: "<b>a</b>"))])
    watcher.poll()
    // With enforcement on, macOS shows its alert for this read and lists the
    // app; the fake stands in for the user picking Allow once.
    pasteboard.onDataRead = { _ in pasteboard.behavior = .ask }

    #expect(watcher.requestAccess() == .asked)

    #expect(pasteboard.dataReads == [.plainText])
    // The read only makes macOS list the app. It is not a capture.
    #expect(sink.captured.isEmpty)
    #expect(sink.skipped.count == 1)
    #expect(
      watcher.accessStatus() == PasteboardAccessStatus(access: .needsAccess, copiesNotSaved: 1))
  }

  @Test(arguments: [PasteboardAccessBehavior.ask, .alwaysAllow, .alwaysDeny])
  func anAppAlreadyListedReadsNothing(behavior: PasteboardAccessBehavior) {
    let watcher = makeWatcher()
    pasteboard.behavior = behavior
    pasteboard.copy([(.plainText, Data(utf8: "a"))])

    #expect(watcher.requestAccess() == .alreadyListed)
    #expect(pasteboard.contentCalls == 0)
  }

  @Test(arguments: [
    [] as [FakePasteboard.Item],
    [[]] as [FakePasteboard.Item],
  ])
  func anEmptyPasteboardHasNothingToRead(items: [FakePasteboard.Item]) {
    let watcher = makeWatcher()
    pasteboard.behavior = .default
    pasteboard.copy(items)

    #expect(watcher.requestAccess() == .nothingToRead)
    #expect(pasteboard.dataReads.isEmpty)
  }

  @Test func aTypeListThatIsNotAnsweredHasNothingToRead() {
    let watcher = makeWatcher()
    pasteboard.behavior = .default
    pasteboard.denyTypes = true
    pasteboard.copy([(.plainText, Data(utf8: "a"))])

    #expect(watcher.requestAccess() == .nothingToRead)
    #expect(pasteboard.dataReads.isEmpty)
  }

  /// The request must not read what capture would never read (AGENTS.md
  /// rule 6), even on a user click.
  @Test(arguments: [PasteboardType.concealed, .transient, .autoGenerated, .toteOwnWrite])
  func aCopyThatIsNeverReadStaysUnread(marker: PasteboardType) {
    let watcher = makeWatcher()
    pasteboard.behavior = .default
    pasteboard.copy([(.plainText, Data(utf8: "hunter2")), (marker, Data())])

    #expect(watcher.requestAccess() == .nothingToRead)
    #expect(pasteboard.dataReads.isEmpty)
  }

  @Test func aConfiguredSkippedTypeStaysUnread() {
    var configuration = ClipboardWatcher.Configuration()
    configuration.skippedTypes = [PasteboardType("com.agilebits.onepassword")]
    let watcher = makeWatcher(configuration: configuration)
    pasteboard.behavior = .default
    pasteboard.copy([
      (.plainText, Data(utf8: "hunter2")), (PasteboardType("com.agilebits.onepassword"), Data()),
    ])

    #expect(watcher.requestAccess() == .nothingToRead)
    #expect(pasteboard.dataReads.isEmpty)
  }

  @Test func theRequestReadsTheFirstTypeOfTheFirstItemOnly() {
    let watcher = makeWatcher()
    pasteboard.behavior = .default
    pasteboard.copy([
      [(.rtf, Data(utf8: "{a}")), (.plainText, Data(utf8: "a"))],
      [(.png, Data([1]))],
    ])

    #expect(watcher.requestAccess() == .asked)
    #expect(pasteboard.dataReads == [.rtf])
  }
}
