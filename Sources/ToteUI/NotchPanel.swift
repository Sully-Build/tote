// Panel setup learned from DynamicNotchKit (MrKai77) and NotchDrop
// (Lakr233), both MIT. NotchDrop activates its app on open; Tote must not.
import AppKit

/// The window that holds one screen's notch.
///
/// Non-activating, so the app in front stays active and Enter can paste into
/// it (AGENTS.md rule 5). It can still become key, so typing reaches the
/// shelf's search field while it is open. It never resizes: `NotchView`
/// animates the shape inside a window sized for the open shelf.
final class NotchPanel: NSPanel {
  /// Esc while the panel is key.
  var onEscape: (() -> Void)?

  init(frame: CGRect) {
    super.init(
      contentRect: frame,
      styleMask: [.borderless, .nonactivatingPanel],
      backing: .buffered,
      defer: true)
    isFloatingPanel = true
    becomesKeyOnlyIfNeeded = false
    // Above the menu bar and its status items, below the screen saver and
    // system alerts (the value NotchDrop uses).
    level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 8)
    collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
    // The helper is an accessory app that is never active. The panel
    // default (hide when the app deactivates) would keep it hidden for good.
    hidesOnDeactivate = false
    isReleasedWhenClosed = false
    isOpaque = false
    backgroundColor = .clear
    // A window shadow would outline the whole transparent window.
    hasShadow = false
    isMovable = false
    isMovableByWindowBackground = false
    acceptsMouseMovedEvents = true
    animationBehavior = .none
    // Closed until the pointer reaches the notch (NotchInteraction).
    ignoresMouseEvents = true
  }

  override var canBecomeKey: Bool { true }
  override var canBecomeMain: Bool { false }

  override func cancelOperation(_ sender: Any?) {
    onEscape?()
  }

  /// A borderless window does not turn Esc into `cancelOperation(_:)` on
  /// its own; only a focused text view does. Until the shelf (S10) has a
  /// search field, Esc arrives here.
  override func keyDown(with event: NSEvent) {
    if event.keyCode == Self.escapeKeyCode {
      onEscape?()
    } else {
      super.keyDown(with: event)
    }
  }

  /// `kVK_Escape` from Carbon's `Events.h`.
  private static let escapeKeyCode: UInt16 = 53
}
