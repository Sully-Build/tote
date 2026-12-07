import Foundation
import Testing

@testable import ToteCore

/// The bridge from capture to the wire: what the helper puts in
/// `status.pasteboardAccess` and how it answers `pasteboard.requestAccess`.
@Suite struct PasteboardAccessWireTests {
  @Test(arguments: [
    (PasteboardAccess.allowed, ToteProtocol.PasteboardAccessState.allowed),
    (.needsAccess, .needsAccess),
    (.denied, .denied),
  ])
  func statusCarriesTheStateAndTheCount(
    access: PasteboardAccess, wire: ToteProtocol.PasteboardAccessState
  ) {
    #expect(
      ToteProtocol.PasteboardAccess(PasteboardAccessStatus(access: access, copiesNotSaved: 7))
        == ToteProtocol.PasteboardAccess(state: wire, copiesNotSaved: 7))
  }
}

@MainActor @Suite struct PasteboardAccessAnswerTests {
  let pasteboard = FakePasteboard()
  let sink = RecordingSink()

  func makeWatcher() -> ClipboardWatcher {
    ClipboardWatcher(
      pasteboard: pasteboard, frontmost: FakeFrontmostApp(), clock: FakeCaptureClock(),
      ticker: FakeTicker(), sink: sink)
  }

  @Test func anUnlistedAppIsAskedAndTheAnswerHoldsTheStateAfterTheRead() {
    let watcher = makeWatcher()
    pasteboard.behavior = .default
    pasteboard.copy([(.plainText, Data(utf8: "a"))])
    watcher.poll()
    // Whatever the user's answer to the alert leaves; Always Deny here so
    // the test can tell the state after the read from the one before it.
    pasteboard.onDataRead = { _ in pasteboard.behavior = .alwaysDeny }

    let answer = watcher.answer(ToteProtocol.PasteboardRequestAccessMessage(id: "r1"))

    #expect(
      answer
        == .pasteboardAccess(
          ToteProtocol.PasteboardAccessMessage(
            replyTo: "r1", result: .asked,
            pasteboardAccess: ToteProtocol.PasteboardAccess(state: .denied, copiesNotSaved: 1))))
  }

  @Test(arguments: [
    (PasteboardAccessBehavior.alwaysAllow, ToteProtocol.PasteboardAccessState.allowed),
    (.alwaysDeny, .denied),
    (.ask, .needsAccess),
  ])
  func aListedAppReadsNothing(
    behavior: PasteboardAccessBehavior, state: ToteProtocol.PasteboardAccessState
  ) {
    let watcher = makeWatcher()
    pasteboard.behavior = behavior
    pasteboard.copy([(.plainText, Data(utf8: "a"))])

    let answer = watcher.answer(ToteProtocol.PasteboardRequestAccessMessage(id: "r2"))

    #expect(
      answer
        == .pasteboardAccess(
          ToteProtocol.PasteboardAccessMessage(
            replyTo: "r2", result: .alreadyListed,
            pasteboardAccess: ToteProtocol.PasteboardAccess(state: state, copiesNotSaved: 0))))
    #expect(pasteboard.contentCalls == 0)
  }

  @Test func anEmptyPasteboardHasNothingToRead() {
    let watcher = makeWatcher()
    pasteboard.behavior = .default
    pasteboard.copy([] as [FakePasteboard.Item])

    let answer = watcher.answer(ToteProtocol.PasteboardRequestAccessMessage(id: "r3"))

    #expect(
      answer
        == .pasteboardAccess(
          ToteProtocol.PasteboardAccessMessage(
            replyTo: "r3", result: .nothingToRead,
            pasteboardAccess: ToteProtocol.PasteboardAccess(
              state: .needsAccess, copiesNotSaved: 0))))
  }
}
