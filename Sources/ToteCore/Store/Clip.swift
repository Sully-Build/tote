import Foundation

/// What a clip is, as the store keeps it. Type detection (S5) picks the kind;
/// the store only keeps it so search (S6) and the shelf can filter by it.
/// Raw values match `ToteProtocol.ClipKind`, so the helper maps one to the
/// other by raw value.
public enum ClipKind: String, Sendable, CaseIterable, Codable {
  case text, link, image, file, color, code, json
}

/// One pasteboard type of a copy and its bytes, as capture read it.
public struct PasteboardRepresentation: Sendable, Equatable {
  /// The pasteboard type (a UTI such as `public.png`).
  public var type: String
  public var data: Data

  public init(type: String, data: Data) {
    self.type = type
    self.data = data
  }
}

/// A copy, ready to store. Capture and filters build it; the store keeps
/// every representation so paste and drag-out can give back the original
/// data types.
public struct NewClip: Sendable, Equatable {
  /// Every pasteboard type of the copy, in pasteboard order.
  public var representations: [PasteboardRepresentation]
  public var kind: ClipKind
  /// Plain text for search and for the card. `nil` for an image or a file.
  public var text: String?
  /// Bundle id of the app the copy came from, if known.
  public var sourceApp: String?

  public init(
    representations: [PasteboardRepresentation], kind: ClipKind, text: String?,
    sourceApp: String?
  ) {
    self.representations = representations
    self.kind = kind
    self.text = text
    self.sourceApp = sourceApp
  }
}

/// A stored clip.
public struct Clip: Sendable, Equatable, Identifiable {
  public typealias ID = Int64

  public var id: ID
  /// SHA-256 over every representation. Two copies with the same hash are
  /// the same clip.
  public var contentHash: String
  public var kind: ClipKind
  public var text: String?
  /// Text that OCR (S14) found in an image clip. Searched like `text`.
  public var ocrText: String?
  public var sourceApp: String?
  /// When the content was last copied. A repeat copy moves it forward;
  /// retention counts from it.
  public var copiedAt: Date
  public var isPinned: Bool
  public var isFavourite: Bool
}

/// One stored pasteboard type of a clip.
public struct StoredRepresentation: Sendable, Equatable {
  /// Where the bytes are. Small data stays in the database; large data is a
  /// file under `dataDir/blobs/`, so images and files cross stdio as a path
  /// (AGENTS.md rule 4).
  public enum Content: Sendable, Equatable {
    case inline(Data)
    case blob(hash: String, url: URL)
  }

  public var type: String
  public var byteCount: Int
  public var content: Content
}

/// The result of `ClipStore.insert(_:)`.
public struct InsertResult: Sendable, Equatable {
  public var clip: Clip
  /// `false` when the content was already stored and only its time moved.
  public var isNew: Bool
}

/// How long clips are kept (DESIGN.md section 0, item 16). Pinned and
/// favourite clips are kept whatever the retention is.
public enum Retention: String, Sendable, CaseIterable, Codable {
  case days7, days15, days30, days90, forever

  public static let `default` = Retention.days30

  /// Days kept, or `nil` for forever.
  public var days: Int? {
    switch self {
    case .days7: 7
    case .days15: 15
    case .days30: 30
    case .days90: 90
    case .forever: nil
    }
  }
}

/// A user collection of clips (DESIGN.md section 3, row 2 chips).
public struct ClipCategory: Sendable, Equatable, Identifiable {
  public typealias ID = Int64

  public var id: ID
  public var name: String
  /// Order of the chip in the shelf, lowest first.
  public var position: Int
}

public enum ClipStoreError: Error, Equatable {
  /// A copy with no representation has nothing to paste back.
  case emptyClip
  case clipNotFound(Clip.ID)
  case categoryNotFound(ClipCategory.ID)
}
