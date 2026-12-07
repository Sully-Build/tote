import Foundation
import Testing

@testable import ToteCore

/// The short message at the top of the shelf after a tool (item R10, user
/// decision Q15): when text capture finds no text, a tool fails, or a rule
/// refuses the result. It hides by itself after `toolMessageDuration`.
/// Driven by `FakeShelfSource` and `FakeScheduler`.
@MainActor @Suite(.timeLimit(.minutes(1))) struct ShelfToolMessageTests {
  typealias Tone = ShelfToolMessage.Tone

  nonisolated static let notSaved = "Not saved"

  /// Every outcome a tool can have, and the message it shows (or none).
  nonisolated static let table: [(ToolOutcome, (title: String, detail: String, tone: Tone)?)] = [
    (.stored(1), nil),
    (.cancelled, nil),
    (.busy, nil),
    (.askedForScreenRecording, nil),
    (.openedScreenRecordingSettings, nil),
    (.notReady, (notSaved, "Tote is still starting", .refused)),
    (.skipped(.paused), (notSaved, "Tote is paused", .refused)),
    (.skipped(.ignoredApp("com.example.secretapp")), (notSaved, "Tote ignores this app", .refused)),
    (
      .skipped(.skippedType("public.utf8-plain-text")),
      (notSaved, "Tote skips this type", .refused)
    ),
    (
      .skipped(.sensitiveType("org.nspasteboard.ConcealedType")),
      (notSaved, "It looks like a secret", .refused)
    ),
    (.skipped(.sensitiveContent(.cardNumber)), (notSaved, "It looks like a secret", .refused)),
    (.skipped(.sensitiveContent(.apiKey)), (notSaved, "It looks like a secret", .refused)),
    (
      .skipped(.tooLarge(byteCount: 9_000_123, limit: 1_048_576)),
      (notSaved, "Too large to save", .refused)
    ),
    (.noText, ("No text found", "Try another area", .nothingFound)),
    (.failed(.capture), (notSaved, "Tote couldn't capture the screen", .failed)),
    (.failed(.textRecognition), (notSaved, "Tote couldn't read the text", .failed)),
    (.failed(.store), (notSaved, "Tote couldn't write its history", .failed)),
    (.storedNotCopied(1), ("Saved, not copied", "Press ⌘C to copy it", .failed)),
  ]

  @Test(arguments: 0..<table.count)
  func eachOutcomeHasItsMessage(_ row: Int) {
    let (outcome, expected) = Self.table[row]
    let message = ShelfToolMessage(outcome)
    #expect(message?.title == expected?.title, "\(outcome)")
    #expect(message?.detail == expected?.detail, "\(outcome)")
    #expect(message?.tone == expected?.tone, "\(outcome)")
  }

  /// The shelf opens again after a tool exactly when there is something to
  /// see there: the new clip, or a message. A cancel stays quiet, and the
  /// permission paths show macOS's own prompt or System Settings instead.
  @Test(arguments: 0..<table.count)
  func theShelfOpensAgainExactlyForANewClipOrAMessage(_ row: Int) {
    let (outcome, _) = Self.table[row]
    let isClip =
      switch outcome {
      case .stored, .storedNotCopied: true
      default: false
      }
    #expect(outcome.reopensShelf == (isClip || ShelfToolMessage(outcome) != nil), "\(outcome)")
  }

  /// AGENTS.md rule 7: the message is fixed text. No app id, type, pattern
  /// name or size from the outcome gets into it.
  @Test func noMessageCarriesWhatTheOutcomeHolds() {
    let words = ["com.example", "public.utf8", "nspasteboard", "card", "api", "9000123", "1048576"]
    for (outcome, _) in Self.table {
      guard let message = ShelfToolMessage(outcome) else { continue }
      let text = (message.title + " " + message.detail).lowercased().replacingOccurrences(
        of: ",", with: "")
      for word in words { #expect(!text.contains(word), "\(outcome)") }
    }
  }

  /// The refusal lines say what R2b's drop look says for the same rule,
  /// so Tote words one reason one way.
  @Test func refusalLinesMatchTheDropLook() {
    #expect(ShelfToolMessage(.skipped(.paused))?.detail == DropRefusalHint.paused.text)
    #expect(ShelfToolMessage(.skipped(.ignoredApp("a")))?.detail == DropRefusalHint.ignoredApp.text)
    #expect(
      ShelfToolMessage(.skipped(.skippedType("a")))?.detail == DropRefusalHint.skippedType.text)
    #expect(
      ShelfToolMessage(.skipped(.tooLarge(byteCount: 2, limit: 1)))?.detail
        == DropRefusalHint.tooLarge.text)
    #expect(ShelfToolMessage(.notReady)?.detail == DropRefusalHint.notReady.text)
    #expect(ShelfToolMessage(.skipped(.paused))?.title == NotchDropLook.refused.text)
  }

  // MARK: the shelf

  let scheduler = FakeScheduler()
  let model: ShelfModel

  init() {
    model = ShelfModel(
      source: FakeShelfSource(ShelfModelTests.clips(3)), scheduler: scheduler,
      now: { ShelfModelTests.now }, calendar: ShelfModelTests.calendar)
  }

  @Test func aMessageShowsAndHidesAfterAFewSeconds() async {
    model.opened()
    await model.settle()

    model.showMessage(for: .noText)

    #expect(model.toolMessage == ShelfToolMessage(.noText))
    #expect(model.shownToolMessage == ShelfToolMessage(.noText))
    #expect(ShelfModel.toolMessageDuration == .seconds(4))
    scheduler.advance(by: .milliseconds(3_900))
    #expect(model.toolMessage != nil)
    scheduler.advance(by: .milliseconds(100))
    #expect(model.toolMessage == nil)
    #expect(scheduler.pendingCount == 0)
  }

  /// A second tool use replaces the message and gives it its full time.
  @Test func aNewMessageReplacesTheOldAndRestartsTheTime() {
    model.showMessage(for: .skipped(.paused))
    scheduler.advance(by: .seconds(3))

    model.showMessage(for: .failed(.capture))

    #expect(model.toolMessage == ShelfToolMessage(.failed(.capture)))
    #expect(scheduler.pendingCount == 1)
    scheduler.advance(by: .milliseconds(3_900))
    #expect(model.toolMessage == ShelfToolMessage(.failed(.capture)))
    scheduler.advance(by: .milliseconds(100))
    #expect(model.toolMessage == nil)
  }

  /// "Not saved" must not stay over the clip the next use just stored.
  @Test(arguments: [ToolOutcome.stored(2), .cancelled, .askedForScreenRecording])
  func aToolUseWithNoMessageClearsTheOldOne(_ outcome: ToolOutcome) {
    model.showMessage(for: .noText)

    model.showMessage(for: outcome)

    #expect(model.toolMessage == nil)
    #expect(scheduler.pendingCount == 0)
  }

  /// The one-time notice fills the card area under the header line; the
  /// message waits under it, as the undo bar does.
  @Test func theNoticeHidesTheMessage() {
    model.offerFirstRunNotice(ledger: ShelfNoticeTests.FakeLedger(), hostName: "Sully")
    model.opened()
    model.showMessage(for: .noText)

    #expect(model.toolMessage != nil)
    #expect(model.shownToolMessage == nil)
    model.dismissNotice()
    #expect(model.shownToolMessage == ShelfToolMessage(.noText))
  }

  /// The timer alone ends the message. A close or an open does not: the
  /// notch tells the shelf of both later, on its own turn, so the close a
  /// tool makes before the loupe, or the open after it, can reach the shelf
  /// after the message is set.
  @Test func closingOrOpeningTheShelfLeavesTheMessageToItsTimer() async {
    model.opened()
    await model.settle()
    model.showMessage(for: .noText)

    model.closed()
    model.opened()
    await model.settle()

    #expect(model.toolMessage == ShelfToolMessage(.noText))
    scheduler.advance(by: ShelfModel.toolMessageDuration)
    #expect(model.toolMessage == nil)
  }
}
