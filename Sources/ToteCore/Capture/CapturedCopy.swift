import Foundation

/// One copy, read whole from the pasteboard: every item, every type.
///
/// This is raw capture output, not the stored clip. The store (S2) turns it
/// into a clip (hash, blobs on disk, dedupe); filters and rules (S4) and type
/// detection (S5) look at it before that.
public struct CapturedCopy: Equatable, Sendable {
  /// The pasteboard `changeCount` the copy was read at.
  public var changeCount: Int
  public var capturedAt: Date
  /// From `org.nspasteboard.source` when the copying app set it, else the
  /// app in front when the change was seen. `nil` when neither is known.
  public var sourceApp: SourceApp?
  /// In pasteboard order. Never empty.
  public var items: [Item]

  public init(changeCount: Int, capturedAt: Date, sourceApp: SourceApp?, items: [Item]) {
    self.changeCount = changeCount
    self.capturedAt = capturedAt
    self.sourceApp = sourceApp
    self.items = items
  }

  /// One pasteboard item (a copy of three files has three).
  public struct Item: Equatable, Sendable {
    /// Every type the item gave data for, in the order the app declared them
    /// (most faithful first).
    public var representations: [Representation]
    /// Types the item declared but gave no data for. Kept so a later slice
    /// can tell "the app failed to give it" from "the app never offered it".
    public var missingTypes: [PasteboardType]

    public init(representations: [Representation], missingTypes: [PasteboardType] = []) {
      self.representations = representations
      self.missingTypes = missingTypes
    }

    public func data(for type: PasteboardType) -> Data? {
      representations.first { $0.type == type }?.data
    }
  }

  public struct Representation: Equatable, Sendable {
    public var type: PasteboardType
    public var data: Data

    public init(type: PasteboardType, data: Data) {
      self.type = type
      self.data = data
    }
  }
}

/// Why a pasteboard change was not captured. Holds types, never content
/// (AGENTS.md rule 7), so it is safe to log and to count in status.
public enum CaptureSkipReason: Equatable, Sendable {
  /// Capture is paused (`ClipboardWatcher.Configuration.paused`). Nothing
  /// was read.
  case paused
  /// Tote wrote this copy itself.
  case ownWrite
  /// The copy carries a type that must never be stored (AGENTS.md rule 6).
  case skippedType(PasteboardType)
  /// The pasteboard was cleared: no items, or items with no types.
  case empty
  /// A read returned `nil` for the type list or for every type: access was
  /// denied or the copying app did not answer.
  case unreadable
  /// Reading the copy took longer than the time limit. Nothing of it is kept.
  case readTimedOut
  /// Another copy replaced this one while it was being read. Nothing of it is
  /// kept, so types of two copies are never mixed; the next poll reads the
  /// new copy.
  case changedWhileReading
  /// macOS would not allow a background read (pasteboard privacy), so
  /// nothing was read, not even the type list. Counted in
  /// `PasteboardAccessStatus.copiesNotSaved`.
  case accessNotAllowed(PasteboardAccess)
}

/// What one poll found.
public enum CaptureOutcome: Equatable, Sendable {
  /// `changeCount` has not moved: nothing was read.
  case unchanged
  case captured(CapturedCopy)
  case skipped(CaptureSkipReason)
}

/// Where captured copies go (the store, after filters and rules). Defined
/// here so capture does not depend on the store; the helper connects them.
@MainActor public protocol CaptureSink: AnyObject {
  func didCapture(_ copy: CapturedCopy)
  /// A change that was not captured. For counts and logs only.
  func didSkip(_ reason: CaptureSkipReason, changeCount: Int)
}

extension CaptureSink {
  public func didSkip(_ reason: CaptureSkipReason, changeCount: Int) {}
}
