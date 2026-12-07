// The real paste adapters. Approach (write the pasteboard, then post Cmd+V
// with CGEvent from a combined-session source) learned from Maccy
// (p0deje/Maccy, MIT); written fresh here.
//
// No test runs these: they would send real keys to the app in front or
// read and prompt for a real permission. The manual checklist in
// slices/S8.md covers them.
import ApplicationServices
import Carbon.HIToolbox
import CoreGraphics

extension SystemPasteboard: PasteboardWriter {}

/// Posts Cmd+V to the app in front. Needs Accessibility; without it macOS
/// drops the events silently, which is why `Paster` checks first.
@MainActor public final class CGEventPasteKeystroke: PasteKeystroke {
  public init() {}

  public func post() {
    let source = CGEventSource(stateID: .combinedSessionState)
    // kVK_ANSI_V is the key where V sits on a US keyboard. See open points
    // in slices/S8.md for other layouts.
    let key = CGKeyCode(kVK_ANSI_V)
    guard let down = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: true),
      let up = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: false)
    else { return }
    // Command only, set on the event itself: the user may still be holding
    // Ctrl+Cmd from a Ctrl+Cmd+digit shortcut (or Shift), and a V with those
    // keys could match the open shortcut (Cmd+Shift+V by default, or one the
    // host set) and open the notch instead of pasting.
    down.flags = .maskCommand
    up.flags = .maskCommand
    down.post(tap: .cgSessionEventTap)
    up.post(tap: .cgSessionEventTap)
  }
}

/// The real Accessibility permission. Inside a host app, macOS asks for
/// and checks the host's grant (RESEARCH.md section 7).
@MainActor public final class SystemAccessibility: AccessibilityAccess {
  public init() {}

  public var isTrusted: Bool { AXIsProcessTrusted() }

  public func requestAccess() {
    // The value of kAXTrustedCheckOptionPrompt, spelled out because the
    // global is not concurrency-safe in Swift 6.
    let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
    _ = AXIsProcessTrustedWithOptions(options)
  }
}
