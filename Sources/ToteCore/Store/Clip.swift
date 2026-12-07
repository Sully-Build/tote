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
  /// The pasteboard type (a UTI such as `public.png`). The same type
  /// capture reads, so the helper hands capture's types over unchanged.
  public var type: PasteboardType
  public var data: Data

  public init(type: PasteboardType, data: Data) {
    self.type = type
    self.data = data
  }
}

/// A copy, ready to store. Capture and filters build it; the store keeps
/// every item and every representation so paste and drag-out can give back
/// the original items with their original data types.
public struct NewClip: Sendable, Equatable {
  /// The pasteboard items of the copy, in pasteboard order (a copy of three
  /// files is three items). Each item lists its types in pasteboard order.
  /// The item boundaries are kept: flattening them would paste three files
  /// back as one item, and two different copies could look the same.
  public var items: [[PasteboardRepresentation]]
  public var kind: ClipKind
  /// Plain text for search and for the card. `nil` for an image or a file.
  public var text: String?
  /// Bundle id of the app the copy came from, if known.
  public var sourceApp: String?
  /// Display name of that app, as capture saw it. Kept so the card can
  /// show it even after the app is removed from the Mac.
  public var sourceAppName: String?
  /// The copy is a screenshot the screenshot folder watcher found (S14), so
  /// the shelf's screenshots chip can show it.
  public var isScreenshot: Bool
  /// Auto-tags type detection (S5) gave the copy. Stored with the clip so
  /// filters never have to run detection over the whole history again.
  public var tags: Set<AutoTag>

  public init(
    items: [[PasteboardRepresentation]], kind: ClipKind, text: String?, sourceApp: String?,
    sourceAppName: String? = nil, isScreenshot: Bool = false, tags: Set<AutoTag> = []
  ) {
    self.items = items
    self.kind = kind
    self.text = text
    self.sourceApp = sourceApp
    self.sourceAppName = sourceAppName
    self.isScreenshot = isScreenshot
    self.tags = tags
  }
}

/// Where an image clip is in OCR (S14). Only image clips have a state; other
/// clips have none (`nil`).
public enum OCRState: String, Sendable, CaseIterable, Codable {
  /// Not read yet. The OCR worker reads these, newest first. Kept in the
  /// database so a helper restart does not lose the queue.
  case pending
  /// Read. `Clip.ocrText` holds the text, or `nil` when there was none.
  case done
  /// The image could not be read (not an image, too large, timed out). Not
  /// tried again in this launch, so one bad image cannot keep the worker
  /// busy forever. A failure that may pass gets one more read at the next
  /// launch (`OCROutcome.failedForNow`, S18).
  case failed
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
  /// `nil` for a clip that is not an image.
  public var ocrState: OCRState?
  /// Bundle id of the source app.
  public var sourceApp: String?
  /// Display name of the source app, as first captured.
  public var sourceAppName: String?
  /// When the content was last copied. A repeat copy moves it forward;
  /// retention counts from it.
  public var copiedAt: Date
  public var isPinned: Bool
  public var isFavourite: Bool
  /// The clip came from the screenshot folder, as first stored.
  public var isScreenshot: Bool
}

/// One stored pasteboard type of one item of a clip.
public struct StoredRepresentation: Sendable, Equatable {
  /// Where the bytes are. Small data stays in the database; large data is a
  /// file under `dataDir/blobs/`, so images and files cross stdio as a path
  /// (AGENTS.md rule 4).
  public enum Content: Sendable, Equatable {
    case inline(Data)
    case blob(hash: String, url: URL)
  }

  /// Index of the pasteboard item this type belongs to, from 0.
  public var item: Int
  public var type: PasteboardType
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
  /// The dot on the chip; `nil` for none (the default).
  public var color: CategoryColor?

  public init(id: ID, name: String, position: Int, color: CategoryColor? = nil) {
    self.id = id
    self.name = name
    self.position = position
    self.color = color
  }
}

/// The colours a user can give a category (S12). A fixed set, stored by
/// name, so the chip colours stay readable on the black panel and a host
/// theme cannot make two of them look the same.
///
/// Our own names and values (AGENTS.md: copy the interaction, not the
/// look). A name this version does not know reads as no colour, so a
/// history written by a newer Tote still opens.
public enum CategoryColor: String, Sendable, Hashable, CaseIterable {
  case red, orange, yellow, green, teal, blue, purple, pink

  /// The dot's colour, sRGB.
  public var rgb: ShelfColor {
    switch self {
    case .red: ShelfColor(hex: "#E5484D")!
    case .orange: ShelfColor(hex: "#F08C3A")!
    case .yellow: ShelfColor(hex: "#EAC54F")!
    case .green: ShelfColor(hex: "#46B37A")!
    case .teal: ShelfColor(hex: "#36B0BC")!
    case .blue: ShelfColor(hex: "#4A8CF0")!
    case .purple: ShelfColor(hex: "#9A6CF0")!
    case .pink: ShelfColor(hex: "#E26AAE")!
    }
  }

  /// The colour's name in the category editor, for VoiceOver and help.
  public var title: String {
    switch self {
    case .red: "Red"
    case .orange: "Orange"
    case .yellow: "Yellow"
    case .green: "Green"
    case .teal: "Teal"
    case .blue: "Blue"
    case .purple: "Purple"
    case .pink: "Pink"
    }
  }
}

public enum ClipStoreError: Error, Equatable {
  /// A copy with no representation has nothing to paste back.
  case emptyClip
  /// The copy has a type that marks it as never to be stored (AGENTS.md
  /// rule 6). Carries the marker type only, never content.
  case neverStoredType(PasteboardType)
  case clipNotFound(Clip.ID)
  case categoryNotFound(ClipCategory.ID)
}
