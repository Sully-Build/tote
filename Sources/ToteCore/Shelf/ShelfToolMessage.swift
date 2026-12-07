import Foundation

/// The short message at the top of the shelf after a tool (item R10, user
/// decision Q15): text capture found no text, a tool failed, or a rule
/// refused the result. Without it the shelf closed for the loupe or the
/// selection and nothing more happened, and the user could not tell a
/// refusal from a click that did nothing.
///
/// Every word is decided here; the view only draws it. A main line and a
/// reason, in the style of R2b's drop look ("Not saved" / "Tote is
/// paused"), and the same reason lines for the same rules. Fixed text only:
/// never the colour, the text, the app or a pattern name (AGENTS.md rule 7).
public struct ShelfToolMessage: Sendable, Equatable {
  /// How the message looks. Grey for all three, as R2b's refused look: a
  /// refusal or an empty area is nothing for the user to fix.
  public enum Tone: Sendable, Equatable {
    /// A rule refused the result (pause, a skip rule, a secret, the size
    /// limit, settings not there yet).
    case refused
    /// The area held no text.
    case nothingFound
    /// Something went wrong: the capture, the read, the store, the copy.
    case failed
  }

  public let title: String
  public let detail: String
  public let tone: Tone

  /// `nil` for an outcome that needs no message: a stored and copied clip
  /// (the shelf opens on it), a cancel, a busy screen, and the permission
  /// paths (macOS shows its own prompt or System Settings).
  public init?(_ outcome: ToolOutcome) {
    let notSaved = NotchDropLook.refused.text
    switch outcome {
    case .stored, .cancelled, .busy, .askedForScreenRecording, .openedScreenRecordingSettings:
      return nil
    case .notReady:
      self.init(notSaved, DropRefusalHint.notReady.text, .refused)
    case .skipped(let reason):
      self.init(notSaved, Self.reason(reason), .refused)
    case .noText:
      self.init("No text found", "Try another area", .nothingFound)
    case .failed(.capture):
      self.init(notSaved, "Tote couldn't capture the screen", .failed)
    case .failed(.textRecognition):
      self.init(notSaved, "Tote couldn't read the text", .failed)
    case .failed(.store):
      self.init(notSaved, "Tote couldn't write its history", .failed)
    case .storedNotCopied:
      // The shelf opens on the new clip, selected, so ⌘C copies it.
      self.init("Saved, not copied", "Press ⌘C to copy it", .failed)
    }
  }

  private init(_ title: String, _ detail: String, _ tone: Tone) {
    self.title = title
    self.detail = detail
    self.tone = tone
  }

  /// R2b's words for the same rule, except a secret: R2b says "The app
  /// marked this private", which is wrong for text Tote read off the screen
  /// itself (no app marked it; a pattern check found it).
  private static func reason(_ reason: CopySkipReason) -> String {
    switch reason {
    case .paused: DropRefusalHint.paused.text
    case .ignoredApp: DropRefusalHint.ignoredApp.text
    case .skippedType: DropRefusalHint.skippedType.text
    case .tooLarge: DropRefusalHint.tooLarge.text
    case .sensitiveType, .sensitiveContent: "It looks like a secret"
    }
  }
}

/// The tool message in the shelf (R10). One at a time: each tool use
/// replaces it, and it hides by itself after `toolMessageDuration`.
extension ShelfModel {
  /// How long a tool message shows: long enough to read two short lines,
  /// shorter than the undo bar's window, since there is nothing to press.
  nonisolated public static let toolMessageDuration: Duration = .seconds(4)

  /// The message to draw now. The one-time notice fills the card area
  /// under the header line, so the message waits under it, as the undo
  /// bar does.
  public var shownToolMessage: ShelfToolMessage? {
    notice == nil ? toolMessage : nil
  }

  /// A tool use finished (`ShelfTools.use`). Its message shows, or, when it
  /// has none, the old message goes, so "Not saved" never stays over the
  /// clip the next use just stored.
  ///
  /// Neither a close nor an open of the shelf ends the message: the notch
  /// tells the shelf of both on a later turn, so the close a tool makes
  /// before the loupe, or the open after it, can arrive after the message
  /// is set. Only its timer and the next tool use end it.
  public func showMessage(for outcome: ToolOutcome) {
    hideToolMessage()
    guard let message = ShelfToolMessage(outcome) else { return }
    toolMessage = message
    toolMessageTimer = scheduler.schedule(after: Self.toolMessageDuration) { [weak self] in
      self?.hideToolMessage()
    }
  }

  public func hideToolMessage() {
    toolMessageTimer?.cancel()
    toolMessageTimer = nil
    toolMessage = nil
  }
}
