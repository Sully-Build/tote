import Foundation
import Testing

@testable import ToteCore

/// B1: a click on a card (or Enter, or Paste As) pastes while the open
/// notch panel is key. Cmd+V must wait until Tote gives key focus back to
/// the app in front; sent earlier, it reaches Tote's panel and macOS beeps.
/// All on fakes and a manual clock: no window, key or pasteboard is real.
@MainActor @Suite struct PasterKeyFocusTests {
  static let text = PasterTests.text
  static let written = PasterTests.written

  @Test func whileToteHoldsKeyFocusNoCmdVIsSentEvenAfterTheOldDelay() {
    let rig = PasteRig(trusted: true, toteHoldsKey: true)
    #expect(rig.paster.perform(.paste, content: Self.text, variant: .original) == .pasted)
    // Longer than the old fixed delay, shorter than the wait limit: the
    // panel has not let go yet, so nothing may be posted.
    rig.scheduler.advance(by: Paster.keyFocusWaitLimit - .milliseconds(1))
    #expect(!rig.log.entries.contains(.keystrokeIntoTote), "Cmd+V reached Tote's own panel")
    #expect(rig.log.entries == [.write(Self.written)])
  }

  @Test func cmdVIsSentOnlyAfterToteLetsGoOfKeyFocus() {
    let rig = PasteRig(trusted: true, toteHoldsKey: true)
    rig.paster.perform(.paste, content: Self.text, variant: .original)
    rig.scheduler.advance(by: .milliseconds(120))
    rig.focus.release()
    // The usual settle after the release, then exactly one Cmd+V, into the
    // app in front.
    rig.scheduler.advance(by: Paster.keystrokeDelay - .milliseconds(1))
    #expect(rig.log.keystrokes == 0)
    rig.scheduler.advance(by: .milliseconds(1))
    #expect(rig.log.entries == [.write(Self.written), .keystroke])
    rig.scheduler.advance(by: .seconds(5))
    #expect(rig.log.entries == [.write(Self.written), .keystroke])
    #expect(rig.skipped.value == 0)
  }

  /// The defined end of the bounded wait: no Cmd+V at all. Posting it
  /// anyway would beep in Tote's panel (or paste into the shelf's search
  /// field); the clip is on the clipboard, so ⌘V by hand still works.
  @Test func whenToteNeverLetsGoTheWaitEndsWithoutCmdV() {
    let rig = PasteRig(trusted: true, toteHoldsKey: true)
    rig.paster.perform(.paste, content: Self.text, variant: .original)
    rig.scheduler.advance(by: Paster.keyFocusWaitLimit)
    #expect(rig.skipped.value == 1)
    #expect(rig.focus.waiters.count == 0, "the wait is dropped, not left behind")
    rig.scheduler.advance(by: .seconds(5))
    #expect(rig.log.entries == [.write(Self.written)])
    #expect(rig.skipped.value == 1)
    #expect(rig.scheduler.pendingCount == 0)
  }

  /// A release after the limit is too late: the user has moved on, and a
  /// Cmd+V now could land somewhere they no longer expect.
  @Test func aReleaseAfterTheLimitSendsNothing() {
    let rig = PasteRig(trusted: true, toteHoldsKey: true)
    rig.paster.perform(.paste, content: Self.text, variant: .original)
    rig.scheduler.advance(by: Paster.keyFocusWaitLimit + .milliseconds(10))
    rig.focus.release()
    rig.scheduler.advance(by: .seconds(5))
    #expect(rig.log.keystrokes == 0)
  }

  /// No Tote window is key (Ctrl+Cmd+digit with the notch closed, the
  /// comparison path in B1): unchanged, Cmd+V after the usual delay.
  @Test func withoutKeyFocusHeldCmdVGoesAfterTheUsualDelay() {
    let rig = PasteRig(trusted: true, toteHoldsKey: false)
    rig.paster.perform(.paste, content: Self.text, variant: .original)
    rig.scheduler.advance(by: Paster.keystrokeDelay - .milliseconds(1))
    #expect(rig.log.keystrokes == 0)
    rig.scheduler.advance(by: .milliseconds(1))
    #expect(rig.log.entries == [.write(Self.written), .keystroke])
    #expect(rig.focus.waiters.count == 0)
  }

  /// Two pastes while the panel is key: the clipboard holds the second
  /// clip, so one Cmd+V goes after the release, not two.
  @Test func twoPastesWhileToteIsKeySendOneCmdV() {
    let rig = PasteRig(trusted: true, toteHoldsKey: true)
    rig.paster.perform(.paste, content: Self.text, variant: .original)
    rig.paster.perform(.paste, content: Self.text, variant: .uppercase)
    #expect(rig.focus.waiters.count == 1, "the first wait is cancelled")
    rig.focus.release()
    rig.scheduler.advance(by: .seconds(5))
    #expect(rig.log.keystrokes == 1)
    #expect(rig.skipped.value == 0)
  }

  /// A copy while a paste waits replaces the clipboard; the waiting Cmd+V
  /// would paste the copy instead.
  @Test func aCopyWhileWaitingCancelsTheCmdV() {
    let rig = PasteRig(trusted: true, toteHoldsKey: true)
    rig.paster.perform(.paste, content: Self.text, variant: .original)
    rig.paster.perform(.copy, content: Self.text, variant: .lowercase)
    rig.focus.release()
    rig.scheduler.advance(by: .seconds(5))
    #expect(rig.log.keystrokes == 0)
    #expect(rig.skipped.value == 0, "a cancelled wait is not a skipped paste")
  }

  /// Without Accessibility there is no Cmd+V to wait for.
  @Test func withoutAccessibilityNothingWaits() {
    let rig = PasteRig(trusted: false, toteHoldsKey: true)
    #expect(
      rig.paster.perform(.paste, content: Self.text, variant: .original)
        == .copiedNeedsAccessibility)
    #expect(rig.focus.waiters.count == 0)
    rig.scheduler.advance(by: .seconds(5))
    #expect(rig.skipped.value == 0)
    #expect(rig.log.keystrokes == 0)
  }
}

/// The waiting list the real notch windows use.
@MainActor @Suite struct KeyFocusWaitersTests {
  final class Runs { var count = 0 }

  @Test func aWaiterRunsOnceWhenToteHoldsNoKeyFocus() {
    let waiters = KeyFocusWaiters()
    let runs = Runs()
    _ = waiters.add { runs.count += 1 }
    #expect(runs.count == 0, "never inside add")
    waiters.check(holdsKeyFocus: true)
    #expect(runs.count == 0)
    waiters.check(holdsKeyFocus: false)
    #expect(runs.count == 1)
    waiters.check(holdsKeyFocus: false)
    #expect(runs.count == 1)
    #expect(waiters.count == 0)
  }

  @Test func aCancelledWaiterNeverRuns() {
    let waiters = KeyFocusWaiters()
    let runs = Runs()
    let handle = waiters.add { runs.count += 1 }
    _ = waiters.add { runs.count += 10 }
    handle.cancel()
    #expect(waiters.count == 1)
    waiters.check(holdsKeyFocus: false)
    #expect(runs.count == 10)
  }

  @Test func aWaiterAddedWhileOthersRunWaitsForTheNextCheck() {
    let waiters = KeyFocusWaiters()
    let runs = Runs()
    _ = waiters.add {
      _ = waiters.add { runs.count += 10 }
      runs.count += 1
    }
    waiters.check(holdsKeyFocus: false)
    #expect(runs.count == 1)
    waiters.check(holdsKeyFocus: false)
    #expect(runs.count == 11)
  }
}
