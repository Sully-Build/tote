import Foundation

/// Writes to the general pasteboard as Tote's own write (AGENTS.md rule 2).
/// `SystemPasteboard.writeOwn` is the real one: it adds the own-write
/// marker, so the watcher does not store a paste from history as a new copy.
@MainActor public protocol PasteboardWriter: AnyObject {
  /// False when nothing was written. The pasteboard may then be empty.
  func writeOwn(_ items: [CapturedCopy.Item]) -> Bool
}

/// Sends Cmd+V to the app in front (AGENTS.md rule 2). The real one posts
/// `CGEvent`s and needs Accessibility; tests use a fake and post nothing.
@MainActor public protocol PasteKeystroke: AnyObject {
  func post()
}

/// The Accessibility permission (AGENTS.md rule 2). Tests never read or ask
/// for the real one.
@MainActor public protocol AccessibilityAccess: AnyObject {
  /// Reads the permission. Never shows a prompt.
  var isTrusted: Bool { get }
  /// Shows the macOS prompt that sends the user to System Settings.
  func requestAccess()
}

/// What the user asked for: paste into the app in front (Enter, a click set
/// to paste, Ctrl+Cmd+digit), or only copy (⌘C, a click set to copy).
public enum PasteRequest: Sendable {
  case paste, copy
}

/// What a paste or copy did. No case holds content (AGENTS.md rule 7).
public enum PasteResult: Sendable, Equatable {
  /// Written, and Cmd+V is on its way to the app in front: once Tote's
  /// windows give up key focus, or never if they keep it too long
  /// (`Paster.keyFocusWaitLimit`).
  case pasted
  /// Written; the user asked for a copy only.
  case copied
  /// Written, but not pasted: Accessibility is not granted, so the user
  /// presses ⌘V (DESIGN.md decision 15).
  case copiedNeedsAccessibility
  /// Nothing to write (a text variant of an image). Clipboard untouched.
  case nothingToPaste
  /// The write failed; the clipboard may be empty. Nothing pasted.
  case writeFailed
  /// The clip could not be read from the store. Nothing written.
  case readFailed
}

extension PasteResult {
  /// The `event.error` the helper sends the host, or `nil` when nothing
  /// went wrong. Names what failed, never the clip (AGENTS.md rule 7).
  public var errorEvent: ToteProtocol.ErrorEventMessage? {
    switch self {
    case .writeFailed:
      ToteProtocol.ErrorEventMessage(
        code: .internal, message: "paste: could not write the clipboard")
    case .readFailed:
      ToteProtocol.ErrorEventMessage(
        code: .internal, message: "paste: could not read the clip from the store")
    case .pasted, .copied, .copiedNeedsAccessibility, .nothingToPaste: nil
    }
  }

  /// DESIGN.md section 3: the notch closes after a paste. Also when the
  /// paste could only copy, since the user now presses ⌘V in the app in
  /// front, which the open notch would cover.
  public var closesNotch: Bool {
    self == .pasted || self == .copiedNeedsAccessibility
  }
}

/// Paste and copy from history (BUILD_PLAN S8). All decisions are here; the
/// system is behind the three protocols.
///
/// Order for a paste: write the clip (marked as own), return so the caller
/// closes the notch, then send Cmd+V once Tote holds no key focus, plus
/// `keystrokeDelay`. The open notch panel is the key window after a click
/// or Enter in the shelf; Cmd+V sent while it is goes to Tote, not to the
/// app the user wants to paste into, and macOS beeps (B1). The panel lets
/// go on a later main-actor turn (the notch closes through observation), so
/// a fixed delay alone cannot promise the order; `keyFocus` can.
@MainActor public final class Paster {
  /// Settle time after Tote holds no key focus (at once, when it held none)
  /// before Cmd+V is sent. Not what makes the order right: the release
  /// signal is. It gives the window server a moment to move keyboard focus
  /// back to the app in front, and keeps the Ctrl+Cmd+digit path (no panel)
  /// as it was.
  public static let keystrokeDelay: Duration = .milliseconds(50)
  /// The longest a paste waits for Tote to give up key focus. The release
  /// normally comes on the next main-actor turn; this only bounds a release
  /// that never comes. After it, no Cmd+V is sent (`onKeystrokeSkipped`).
  public static let keyFocusWaitLimit: Duration = .milliseconds(500)

  /// What the host is told when a paste's Cmd+V was not sent because Tote
  /// kept key focus past `keyFocusWaitLimit`. Names what failed, never the
  /// clip (AGENTS.md rule 7). The clip is on the clipboard, so the host can
  /// tell the user to press ⌘V.
  public static let keystrokeSkippedError = ToteProtocol.ErrorEventMessage(
    code: .internal,
    message: "paste: Cmd+V not sent because Tote kept key focus; the clip is on the clipboard")

  /// Tote's windows. `nil`: Tote has none (headless), so never holds key.
  public weak var keyFocus: (any KeyFocusHolder)?
  /// Called when a paste's Cmd+V was not sent because Tote kept key focus
  /// past `keyFocusWaitLimit`. The helper logs it and sends the host
  /// `keystrokeSkippedError`.
  public var onKeystrokeSkipped: (@MainActor () -> Void)?

  private let pasteboard: any PasteboardWriter
  private let keystroke: any PasteKeystroke
  private let accessibility: any AccessibilityAccess
  private let scheduler: any NotchScheduler

  /// The Cmd+V on its way: the wait for key focus, its limit, the delay.
  private var pendingKeystroke: [any NotchCancellable] = []
  /// A paste could only copy, and no paste has worked since.
  private var pasteFellBackToCopy = false
  private var askedForAccess = false

  public init(
    pasteboard: any PasteboardWriter, keystroke: any PasteKeystroke,
    accessibility: any AccessibilityAccess, scheduler: any NotchScheduler
  ) {
    self.pasteboard = pasteboard
    self.keystroke = keystroke
    self.accessibility = accessibility
    self.scheduler = scheduler
  }

  /// For status (`needsAccessibility`): the user tried to paste and Tote
  /// could only copy. False again as soon as the permission is granted, so
  /// the host stops asking without waiting for another paste.
  public var needsAccessibility: Bool {
    pasteFellBackToCopy && !accessibility.isTrusted
  }

  /// Ctrl+Cmd+digit: pastes the clip at `index` (0 is the newest) with all
  /// its types. Past the end of the history it does nothing.
  @discardableResult
  public func pasteRecent(index: Int, from store: ClipStore) -> PasteResult {
    let content: ClipContent?
    do {
      content = try store.recentContent(at: index)
    } catch {
      return .readFailed
    }
    guard let content else { return .nothingToPaste }
    return perform(.paste, content: content, variant: .original)
  }

  @discardableResult
  public func perform(_ request: PasteRequest, content: ClipContent, variant: PasteVariant)
    -> PasteResult
  {
    guard let items = PasteContent.items(for: content, variant: variant) else {
      return .nothingToPaste
    }
    // A Cmd+V still waiting belongs to the last write; this write replaces
    // what it would paste.
    cancelPendingKeystroke()
    guard pasteboard.writeOwn(items) else { return .writeFailed }
    guard request == .paste else { return .copied }

    guard accessibility.isTrusted else {
      pasteFellBackToCopy = true
      // DESIGN.md section 6: asked on the first paste. Once per run: the
      // prompt on every paste would be a nag, and the host has a Grant
      // button (decision 24) for later.
      if !askedForAccess {
        askedForAccess = true
        accessibility.requestAccess()
      }
      return .copiedNeedsAccessibility
    }
    pasteFellBackToCopy = false
    sendKeystrokeOnceKeyFocusIsFree()
    return .pasted
  }

  /// B1: Cmd+V only once no Tote window is key. A bounded wait: if Tote
  /// keeps key focus past `keyFocusWaitLimit`, no Cmd+V is sent at all.
  /// Posting it anyway would beep in Tote's panel, or paste into the
  /// shelf's search field; the clip is already on the clipboard, so ⌘V by
  /// hand still works.
  private func sendKeystrokeOnceKeyFocusIsFree() {
    guard let keyFocus, keyFocus.holdsKeyFocus else { return sendKeystrokeAfterDelay() }
    pendingKeystroke.append(
      scheduler.schedule(after: Self.keyFocusWaitLimit) { [weak self] in
        guard let self else { return }
        self.cancelPendingKeystroke()
        self.onKeystrokeSkipped?()
      })
    pendingKeystroke.append(
      keyFocus.whenKeyFocusReleased { [weak self] in
        guard let self else { return }
        // Stops the limit; this wait is done.
        self.cancelPendingKeystroke()
        self.sendKeystrokeAfterDelay()
      })
  }

  private func sendKeystrokeAfterDelay() {
    pendingKeystroke.append(
      scheduler.schedule(after: Self.keystrokeDelay) { [weak self] in
        self?.pendingKeystroke.removeAll()
        self?.keystroke.post()
      })
  }

  private func cancelPendingKeystroke() {
    for pending in pendingKeystroke { pending.cancel() }
    pendingKeystroke.removeAll()
  }
}
