import CoreGraphics
import Testing

@testable import ToteCore

/// Points on the 14-inch fixture. Closed notch body: x 664..848, y 950..982.
/// Peek body: x 658..854, y 946..982. Open body: x 378..1134, y 682..982.
private enum At {
  static let onNotch = CGPoint(x: 700, y: 970)
  static let farAway = CGPoint(x: 100, y: 100)
  static let inShelf = CGPoint(x: 500, y: 800)
  static let besideNotch = CGPoint(x: 660, y: 970)  // in peek growth only
}

@Suite struct NotchInteractionTests {
  func makeInteraction() -> NotchInteraction {
    NotchInteraction(geometry: .make(for: ScreenFixtures.macBookPro14, style: .notch))
  }

  @Test func startsClosedAndIgnoresTheMouse() {
    let notch = makeInteraction()
    #expect(notch.phase == .closed)
    #expect(notch.acceptsMouse == false)
  }

  @Test func restingOnTheNotchForTheHoverDelayGrowsItALittle() {
    var notch = makeInteraction()
    #expect(notch.handle(.pointerMoved(At.onNotch)) == [.start(.hover, after: .milliseconds(300))])
    #expect(notch.phase == .closed)
    #expect(notch.acceptsMouse, "the panel must take the click that opens it")
    #expect(notch.handle(.hoverDelayElapsed) == [])
    #expect(notch.phase == .peek)
  }

  @Test func movingWithinTheNotchDoesNotRestartTheHoverDelay() {
    var notch = makeInteraction()
    _ = notch.handle(.pointerMoved(At.onNotch))
    #expect(notch.handle(.pointerMoved(CGPoint(x: 710, y: 975))) == [])
  }

  @Test func leavingBeforeTheHoverDelayCancelsIt() {
    var notch = makeInteraction()
    _ = notch.handle(.pointerMoved(At.onNotch))
    #expect(notch.handle(.pointerMoved(At.farAway)) == [.cancel(.hover)])
    #expect(notch.acceptsMouse == false)
    // A late timer fire is ignored.
    _ = notch.handle(.hoverDelayElapsed)
    #expect(notch.phase == .closed)
  }

  @Test func clickOnTheClosedNotchOpensItWithoutWaitingForHover() {
    var notch = makeInteraction()
    _ = notch.handle(.pointerMoved(At.onNotch))
    #expect(notch.handle(.pointerDown(At.onNotch)) == [.cancel(.hover)])
    #expect(notch.phase == .open)
  }

  @Test func clickOnThePeekOpensIt() {
    var notch = makeInteraction()
    _ = notch.handle(.pointerMoved(At.onNotch))
    _ = notch.handle(.hoverDelayElapsed)
    #expect(notch.handle(.pointerDown(At.besideNotch)) == [])
    #expect(notch.phase == .open)
  }

  @Test func theShortcutOpensItFromAnywhere() {
    var notch = makeInteraction()
    #expect(notch.handle(.openRequested) == [])
    #expect(notch.phase == .open)
    #expect(notch.acceptsMouse)
  }

  /// decisions.md Q3 (FINAL): the open shortcut only opens, it never
  /// toggles. Pressed on an open shelf it does nothing, so a second press
  /// cannot close the shelf the user is about to pick from.
  static let shortcutFromEveryPhase: [(String, [NotchEvent])] = [
    ("closed", []),
    ("peek", [.pointerMoved(At.onNotch), .hoverDelayElapsed]),
    ("open by click", [.pointerMoved(At.onNotch), .pointerDown(At.onNotch)]),
    ("open by shortcut", [.openRequested]),
  ]

  @Test(arguments: shortcutFromEveryPhase)
  func theShortcutOnlyOpens(from name: String, steps: [NotchEvent]) {
    var notch = makeInteraction()
    for step in steps { _ = notch.handle(step) }
    _ = notch.handle(.openRequested)
    #expect(notch.phase == .open, "\(name)")
  }

  @Test func openedByShortcutItStaysOpenWhileThePointerIsElsewhere() {
    var notch = makeInteraction()
    _ = notch.handle(.pointerMoved(At.farAway))
    _ = notch.handle(.openRequested)
    // The pointer never entered, so moving it is not "leaving".
    #expect(notch.handle(.pointerMoved(CGPoint(x: 120, y: 90))) == [])
    #expect(notch.phase == .open)
  }

  @Test func mouseLeavingTheOpenShelfClosesItAfterTheLeaveDelay() {
    var notch = openWithPointerInShelf()
    #expect(notch.handle(.pointerMoved(At.farAway)) == [.start(.leave, after: .milliseconds(400))])
    #expect(notch.phase == .open)
    #expect(notch.handle(.leaveDelayElapsed) == [])
    #expect(notch.phase == .closed)
  }

  @Test func comingBackBeforeTheLeaveDelayKeepsItOpen() {
    var notch = openWithPointerInShelf()
    _ = notch.handle(.pointerMoved(At.farAway))
    #expect(notch.handle(.pointerMoved(At.inShelf)) == [.cancel(.leave)])
    _ = notch.handle(.leaveDelayElapsed)  // late fire
    #expect(notch.phase == .open)
  }

  @Test func leavingThePeekShrinksItAfterTheLeaveDelay() {
    var notch = makeInteraction()
    _ = notch.handle(.pointerMoved(At.onNotch))
    _ = notch.handle(.hoverDelayElapsed)
    #expect(notch.handle(.pointerMoved(At.farAway)) == [.start(.leave, after: .milliseconds(400))])
    _ = notch.handle(.leaveDelayElapsed)
    #expect(notch.phase == .closed)
  }

  @Test(arguments: [NotchEvent.escape, .pasted, .closeRequested, .pointerDown(At.farAway)])
  func escPasteAndClickOutsideCloseTheOpenShelfAtOnce(event: NotchEvent) {
    var notch = openWithPointerInShelf()
    #expect(notch.handle(event) == [])
    #expect(notch.phase == .closed)
  }

  @Test func closingCancelsAPendingLeaveDelay() {
    var notch = openWithPointerInShelf()
    _ = notch.handle(.pointerMoved(At.farAway))
    #expect(notch.handle(.escape) == [.cancel(.leave)])
  }

  @Test func clickInsideTheOpenShelfKeepsItOpen() {
    var notch = openWithPointerInShelf()
    #expect(notch.handle(.pointerDown(At.inShelf)) == [])
    #expect(notch.phase == .open)
  }

  @Test func afterEscOverTheNotchItDoesNotPeekAgainUntilThePointerLeaves() {
    var notch = makeInteraction()
    _ = notch.handle(.pointerMoved(At.onNotch))
    _ = notch.handle(.pointerDown(At.onNotch))
    _ = notch.handle(.escape)
    #expect(notch.phase == .closed)
    // Still on the notch: no new hover delay.
    #expect(notch.handle(.pointerMoved(CGPoint(x: 705, y: 970))) == [])
    // Leave and come back: hover works again.
    _ = notch.handle(.pointerMoved(At.farAway))
    #expect(notch.handle(.pointerMoved(At.onNotch)) == [.start(.hover, after: .milliseconds(300))])
  }

  @Test func clicksAndKeysWhileClosedChangeNothing() {
    var notch = makeInteraction()
    for event in [NotchEvent.pointerDown(At.farAway), .escape, .pasted, .leaveDelayElapsed] {
      #expect(notch.handle(event) == [])
      #expect(notch.phase == .closed)
    }
  }

  private func openWithPointerInShelf() -> NotchInteraction {
    var notch = makeInteraction()
    _ = notch.handle(.pointerMoved(At.onNotch))
    _ = notch.handle(.pointerDown(At.onNotch))
    _ = notch.handle(.pointerMoved(At.inShelf))
    precondition(notch.phase == .open)
    return notch
  }
}
