// Panel setup learned from DynamicNotchKit (MrKai77) and NotchDrop
// (Lakr233), both MIT. NotchDrop activates its app on open; Tote must not.
import AppKit
import ToteCore

/// The window that holds one screen's notch.
///
/// Non-activating, so the app in front stays active and Enter can paste into
/// it (AGENTS.md rule 5). It can still become key, so typing reaches the
/// shelf's search field while it is open. It never resizes: `NotchView`
/// animates the shape inside a window sized for the open shelf.
final class NotchPanel: NSPanel {
  /// Esc while the panel is key.
  var onEscape: (() -> Void)?
  /// Any other key while the panel is key and no text field took it: the
  /// shelf's card row (`ShelfModel.handle`). Returns whether it used it.
  var onKey: ((ShelfKeyPress) -> Bool)?
  /// Every key, before a text field or the card row sees it: the open card
  /// menu takes all keys, and Ctrl+Return opens it (item R4a,
  /// `ShelfModel.handleBeforeText`). Returns whether it used the key.
  var onKeyFirst: ((ShelfKeyPress) -> Bool)?
  /// A right click (or Control-click) at a screen point: the card under the
  /// pointer opens Tote's card menu (item R4a). Returns whether it did; if
  /// not, the click goes on (a chip's own menu).
  var onRightClick: ((CGPoint) -> Bool)?
  /// A plain press on a card's three dots (`MenuAnchorView`), with that
  /// card and the screen point: Tote's card menu opens on the press, not
  /// the release, so the button can be held and dragged onto a row (item
  /// R7). Returns whether it opened; if not, the press goes on.
  var onMoreButtonPress: ((Clip.ID, CGPoint) -> Bool)?
  /// A plain press on a control with a menu (`ControlMenuAnchorView`: the
  /// types chip, a preview button), with its owner and the screen point:
  /// its menu opens on the press, as the three dots' (item R4b, R7's
  /// rule). Returns whether it took the press; if not, the press goes on
  /// (a category chip's press filters).
  var onControlPress: ((ControlMenu.Owner, CGPoint) -> Bool)?
  /// The button of a press that opened Tote's menu, while it is down. Its
  /// drag and release go to the menu (the controller's monitors) and not
  /// to the views: the card under it must not take them as a tap (which
  /// pastes) or a drag-out (S13).
  private var menuPress: MenuPress?
  /// Sees each event the panel passes on to AppKit (and so to the views),
  /// for a test: AppKit does not hand events to the views of a window
  /// that is not on screen.
  var onPassOn: ((NSEvent) -> Void)?

  private enum MenuPress {
    case left, right

    init(_ down: NSEvent.EventType) {
      self = down == .rightMouseDown ? .right : .left
    }

    func owns(_ type: NSEvent.EventType) -> Bool {
      switch self {
      case .left: type == .leftMouseDragged || type == .leftMouseUp
      case .right: type == .rightMouseDragged || type == .rightMouseUp
      }
    }

    func ends(with type: NSEvent.EventType) -> Bool {
      type == (self == .left ? .leftMouseUp : .rightMouseUp)
    }
  }
  /// Whether the panel may become key: only while its shelf is open
  /// (`NotchWindowController.apply`). A closed panel that could still take
  /// key would get it back from AppKit when another Tote panel orders out,
  /// and a paste's Cmd+V would beep there instead of pasting (B1).
  var allowsKey = false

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

  override var canBecomeKey: Bool { allowsKey }
  override var canBecomeMain: Bool { false }

  /// The first stop of every event in this window. Keys go to the card
  /// menu before the search field's editor can take them, and a right
  /// click or a press on the three dots opens Tote's menu instead of an
  /// AppKit one (R4a), on the press (R7).
  override func sendEvent(_ event: NSEvent) {
    if let press = menuPress, press.owns(event.type) {
      if press.ends(with: event.type) { menuPress = nil }
      return
    }
    if Self.isMouseDown(event) { menuPress = nil }
    if Self.isRightClick(event),
      onRightClick?(convertPoint(toScreen: event.locationInWindow)) == true
    {
      menuPress = MenuPress(event.type)
      return
    }
    if event.type == .leftMouseDown,
      let dots = MenuAnchorView.at(event.locationInWindow, in: contentView),
      onMoreButtonPress?(dots.clipID, convertPoint(toScreen: event.locationInWindow)) == true
    {
      menuPress = .left
      return
    }
    if event.type == .leftMouseDown,
      let control = ControlMenuAnchorView.at(event.locationInWindow, in: contentView),
      let owner = control.owner,
      onControlPress?(owner, convertPoint(toScreen: event.locationInWindow)) == true
    {
      menuPress = .left
      return
    }
    if event.type == .keyDown, let press = ShelfKeyPress(event: event),
      onKeyFirst?(press) == true
    {
      return
    }
    onPassOn?(event)
    super.sendEvent(event)
  }

  private static func isMouseDown(_ event: NSEvent) -> Bool {
    [.leftMouseDown, .rightMouseDown, .otherMouseDown].contains(event.type)
  }

  static func isRightClick(_ event: NSEvent) -> Bool {
    event.type == .rightMouseDown
      || (event.type == .leftMouseDown && event.modifierFlags.contains(.control))
  }

  override func cancelOperation(_ sender: Any?) {
    onEscape?()
  }

  /// Keys reach the window when no view takes them: the card row has no
  /// AppKit view of its own, so its arrows, Space and Enter arrive here. A
  /// borderless window does not turn Esc into `cancelOperation(_:)` on its
  /// own (only a focused text view does), so Esc is caught here too.
  override func keyDown(with event: NSEvent) {
    if event.keyCode == Self.escapeKeyCode {
      onEscape?()
    } else if let press = ShelfKeyPress(event: event), onKey?(press) == true {
      return
    } else {
      super.keyDown(with: event)
    }
  }

  /// Command keys come here before `keyDown`. The shelf gets the first
  /// look (Command-C copies the selected card). The helper has no Edit menu
  /// (it is an accessory app), so nothing would give the search field its
  /// cut, copy, paste, select all and undo; they are sent here instead.
  override func performKeyEquivalent(with event: NSEvent) -> Bool {
    if let press = ShelfKeyPress(event: event), onKeyFirst?(press) == true { return true }
    if let press = ShelfKeyPress(event: event), onKey?(press) == true { return true }
    if firstResponder is NSText, let action = Self.editAction(for: event) {
      return NSApp.sendAction(action, to: nil, from: self)
    }
    return super.performKeyEquivalent(with: event)
  }

  private static func editAction(for event: NSEvent) -> Selector? {
    let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
    switch (flags, event.charactersIgnoringModifiers) {
    case (.command, "x"): return #selector(NSText.cut(_:))
    case (.command, "c"): return #selector(NSText.copy(_:))
    case (.command, "v"): return #selector(NSText.paste(_:))
    case (.command, "a"): return #selector(NSText.selectAll(_:))
    case (.command, "z"): return Selector(("undo:"))
    case ([.command, .shift], "z"), ([.command, .shift], "Z"): return Selector(("redo:"))
    default: return nil
    }
  }

  /// `kVK_Escape` from Carbon's `Events.h`.
  private static let escapeKeyCode: UInt16 = 53
}
