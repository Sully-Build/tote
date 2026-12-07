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
    #expect(panel.canBecomeKey)
    #expect(!panel.canBecomeMain)
    #expect(!panel.becomesKeyOnlyIfNeeded)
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

  @Test func isNotShownWhenCreated() {
    #expect(!panel.isVisible)
  }
}
