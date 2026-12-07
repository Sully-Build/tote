import AppKit
import Testing

@testable import ToteUI

/// The panel is created but never ordered front, so nothing appears on
/// screen. These flags are what keep Tote from stealing focus and keep it
/// above fullscreen apps (DESIGN.md section 3, "Focus" and "Fullscreen").
@MainActor @Suite struct NotchPanelTests {
  let panel = NotchPanel(frame: CGRect(x: 0, y: 0, width: 784, height: 300))

  @Test func isABorderlessPanelThatNeverActivatesTheApp() {
    #expect(panel.styleMask.contains(.nonactivatingPanel))
    #expect(panel.styleMask.contains(.borderless))
    #expect(!panel.styleMask.contains(.titled))
  }

  @Test func canTakeKeyForTypingButNeverBecomesMain() {
    panel.allowsKey = true
    #expect(panel.canBecomeKey)
    #expect(!panel.canBecomeMain)
    #expect(!panel.becomesKeyOnlyIfNeeded)
  }

  /// B1: a closed panel must not take key focus back when another Tote
  /// panel orders out, or the paste's Cmd+V beeps in Tote. A new panel is
  /// closed; the controller allows key only while its shelf is open.
  @Test func takesKeyOnlyWhileItsShelfIsOpen() {
    #expect(!panel.canBecomeKey)
    panel.allowsKey = true
    #expect(panel.canBecomeKey)
    panel.allowsKey = false
    #expect(!panel.canBecomeKey)
  }

  @Test func sitsAboveTheMenuBarOnEverySpaceAndOverFullscreenApps() {
    #expect(panel.level.rawValue > NSWindow.Level.statusBar.rawValue)
    #expect(panel.level.rawValue < NSWindow.Level.screenSaver.rawValue)
    #expect(panel.collectionBehavior.contains(.canJoinAllSpaces))
    #expect(panel.collectionBehavior.contains(.fullScreenAuxiliary))
    #expect(panel.collectionBehavior.contains(.stationary))
    #expect(panel.collectionBehavior.contains(.ignoresCycle))
  }

  @Test func staysVisibleWhileTheHelperIsNeverTheActiveApp() {
    #expect(!panel.hidesOnDeactivate)
    #expect(!panel.isReleasedWhenClosed)
  }

  @Test func isTransparentOutsideTheShapeAndCannotBeMoved() {
    #expect(!panel.isOpaque)
    #expect(panel.backgroundColor == .clear)
    #expect(!panel.hasShadow)
    #expect(!panel.isMovable)
    #expect(panel.ignoresMouseEvents, "closed panels let clicks reach the menu bar")
  }

  @Test func escCallsTheHandler() {
    var escapes = 0
    panel.onEscape = { escapes += 1 }
    panel.cancelOperation(nil)
    #expect(escapes == 1)
  }

  /// A synthetic event, handed straight to the panel: nothing is typed on
  /// the real keyboard. Covers the case where no view in the panel turns
  /// Esc into `cancelOperation(_:)` (no text field has focus yet in S9).
  /// Other keys are not sent here: AppKit beeps for a key nobody handles.
  @Test func escKeyDownCallsTheHandler() throws {
    var escapes = 0
    panel.onEscape = { escapes += 1 }
    panel.keyDown(with: try #require(Self.key(code: 53, characters: "\u{1b}")))
    #expect(escapes == 1)
  }

  private static func key(code: UInt16, characters: String) -> NSEvent? {
    NSEvent.keyEvent(
      with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
      context: nil, characters: characters, charactersIgnoringModifiers: characters,
      isARepeat: false, keyCode: code)
  }

  @Test func isNotShownWhenCreated() {
    #expect(!panel.isVisible)
  }
}
