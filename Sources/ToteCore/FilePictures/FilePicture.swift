import CoreGraphics
import Foundation

/// What a picture of a file is made for (item R8). Each has its own size
/// cap, so a 100-megapixel photo or a 500-page PDF never decodes at full
/// size for a 240 pt card.
public enum FilePictureSize: Sendable, Hashable {
  /// A shelf or expanded-view card.
  case card
  /// The preview panel: larger, made only while the panel shows the clip.
  case preview

  /// Longest side in pixels. The card value matches the image cards'
  /// (`ImageIOThumbnails.maxPixelSize`: twice the card width, for Retina);
  /// the preview's is the image preview's (`PreviewLimits`).
  public var maxPixelSize: Int {
    switch self {
    case .card: 520
    case .preview: PreviewLimits.pictureMaxPixelSize
    }
  }
}

/// One version of a file, from its metadata only (never its content). A
/// picture is cached under it, so a file that was saved again (a new
/// modification date or size) gets a new picture instead of the old one.
public struct FileStamp: Sendable, Hashable {
  public var modified: Date?
  public var byteCount: Int64?
  public var isFolder: Bool

  public init(modified: Date?, byteCount: Int64?, isFolder: Bool) {
    self.modified = modified
    self.byteCount = byteCount
    self.isFolder = isFolder
  }
}

/// What the file system says about the path a file clip holds.
public enum FileLookup: Sendable, Equatable {
  /// Nothing is at the path: the file was moved, renamed or deleted, or
  /// its disk is not mounted.
  case missing
  /// Something is there, but its metadata cannot be read (no access).
  case unreadable
  case found(FileStamp)
}

/// A picture Quick Look made of a file.
public struct FilePicture: Sendable, Equatable {
  public enum Kind: Sendable, Equatable {
    /// The file's own content: a photo, a PDF page, a video frame.
    case content
    /// An icon: a folder's, or the type's icon for a file Quick Look
    /// cannot draw (a zip). Drawn centred, never stretched over the card.
    case icon
  }

  public var image: CGImage
  public var kind: Kind

  public init(image: CGImage, kind: Kind) {
    self.image = image
    self.kind = kind
  }

  /// What the picture costs the shared card picture cache: its decoded
  /// bytes (S18 counts bytes, not pictures).
  public var cost: Int { image.bytesPerRow * image.height }
}

/// The answer to one picture request.
public enum FilePictureOutcome: Sendable, Equatable {
  case picture(FilePicture)
  /// No file at the path.
  case missing
  /// Quick Look could not draw it (no read access, a damaged file).
  case failed
  /// No answer within `FilePictures.timeLimit` (a slow or dead network
  /// disk, a huge file). The request was cancelled.
  case timedOut
}

/// Makes pictures of files: the system side of item R8, behind a protocol
/// (AGENTS.md rule 2) so no test runs Quick Look or reads a real file.
/// `QuickLookFilePictures` is the real one.
public protocol FilePictureMaker: Sendable {
  /// The file's stamp, from its metadata. May block on a slow disk; the
  /// caller does not wait past its time limit.
  func lookup(_ url: URL) async -> FileLookup
  /// A picture no larger than `maxPixelSize` on its longest side, or `nil`
  /// when none can be made. `iconOnly` asks for the Finder icon (folders).
  /// Must stop, and give up the work, when the calling task is cancelled.
  func picture(of url: URL, maxPixelSize: Int, iconOnly: Bool) async -> FilePicture?
}

/// The choices of item R8 that do not depend on the system.
public enum FilePictureRules {
  /// A folder shows its Finder icon, not a picture of its content
  /// (lead decision): Quick Look would draw only the icon anyway, and
  /// asking for the icon alone never lists the folder.
  public static func iconOnly(_ stamp: FileStamp) -> Bool { stamp.isFolder }

  /// A card of 2 or more files says it is a stack (user decision 3).
  public static func showsStack(fileCount: Int) -> Bool { fileCount >= 2 }
}

/// What a file card draws in its body (item R8). Built from the file
/// count and the answer for the first file; the view makes no choice.
public struct FileCardLook: Sendable, Equatable {
  public enum Face: Sendable, Equatable {
    /// Today's look (S10): an SF Symbol and the "12 files" caption. Shown
    /// while the picture loads and whenever there is none (a missing,
    /// moved or unreadable file, a time-out, a clip with no path).
    case symbol(String)
    /// A folder or type icon, centred, with the same caption.
    case icon(CGImage)
    /// The file's content, full-bleed like an image card.
    case picture(CGImage)
  }

  public let face: Face
  /// Draw the stack sign: always for 2 or more files, whatever the face.
  public let showsStack: Bool

  /// `outcome` is the answer for the first file (`nil`: none yet). A copy
  /// of 10,000 files still asks for one picture only, the first file's.
  public init(fileCount: Int, outcome: FilePictureOutcome?) {
    showsStack = FilePictureRules.showsStack(fileCount: fileCount)
    switch outcome {
    case .picture(let picture) where picture.kind == .content:
      face = .picture(picture.image)
    case .picture(let picture):
      face = .icon(picture.image)
    case .missing, .failed, .timedOut, nil:
      face = .symbol(showsStack ? "doc.on.doc" : "doc")
    }
  }

  /// Whether the face fills the card (the footer then needs its gradient).
  public var isFullBleed: Bool {
    if case .picture = face { return true }
    return false
  }
}
