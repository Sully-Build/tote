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
  /// Written, and Cmd+V is on its way to the app in front.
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
/// closes the notch, then send Cmd+V after `keystrokeDelay`. The notch panel
/// can be the key window; Cmd+V sent while it is would go to Tote, not to
/// the app the user wants to paste into.
@MainActor public final class Paster {
  /// Time for the closing notch panel to give key focus back to the app in
  /// front before Cmd+V is sent.
  public static let keystrokeDelay: Duration = .milliseconds(50)

  private let pasteboard: any PasteboardWriter
  private let keystroke: any PasteKeystroke
  private let accessibility: any AccessibilityAccess
  private let scheduler: any NotchScheduler

  private var pendingKeystroke: (any NotchCancellable)?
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
    pendingKeystroke?.cancel()
    pendingKeystroke = nil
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
    pendingKeystroke = scheduler.schedule(after: Self.keystrokeDelay) { [weak self] in
      self?.pendingKeystroke = nil
      self?.keystroke.post()
    }
    return .pasted
  }
}
