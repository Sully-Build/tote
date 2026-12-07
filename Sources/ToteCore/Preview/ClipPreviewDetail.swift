import CoreGraphics
import Foundation

/// How much of a clip the preview panel reads. Every limit keeps one
/// preview cheap whatever the clip holds (ENV-1 worst-case rule): a clip
/// can be hundreds of megabytes of text or a 5K screenshot, and the panel
/// opens on a key press.
public enum PreviewLimits {
  /// Unicode scalars of text (and of OCR text) the panel shows. More than
  /// fits on screen; laying out much more in SwiftUI takes long enough to
  /// stutter while the user arrows through cards.
  public static let text = 10_000
  /// File names listed for a copy of many files.
  public static let fileNames = 50
  /// File rows counted at most. A copy can be 100,000 files; counting them
  /// all reads every row (S10 review, finding 2). Past the cap the panel
  /// says "10,000+ files".
  public static let fileCountCap = 10_000
  /// Longest side of the decoded picture: the panel is about 800 pt wide,
  /// so 1600 px is sharp on Retina.
  public static let pictureMaxPixelSize = 1_600
  /// Bytes of a link's title read from the clip.
  public static let linkTitleBytes = 1_024
}

/// The picture of an image clip, as the panel shows it.
public struct PreviewPicture: Sendable, Equatable {
  /// Decoded with its longest side at most `PreviewLimits.pictureMaxPixelSize`.
  /// `nil` when the bytes are not a picture ImageIO can read.
  public var image: CGImage?
  /// The size of the original, for the details.
  public var pixelWidth: Int?
  public var pixelHeight: Int?
  /// Size of the stored picture in bytes.
  public var byteCount: Int

  public init(image: CGImage?, pixelWidth: Int?, pixelHeight: Int?, byteCount: Int) {
    self.image = image
    self.pixelWidth = pixelWidth
    self.pixelHeight = pixelHeight
    self.byteCount = byteCount
  }
}

/// What the preview panel reads for one clip, beyond what its card already
/// has. Loaded only when the panel opens on that clip, off the main actor,
/// and bounded by `PreviewLimits`.
public struct ClipPreviewDetail: Sendable, Equatable {
  /// The first `PreviewLimits.text` scalars of the clip text.
  public var text: String?
  /// Length of the whole text in Unicode scalars (code points).
  public var textLength: Int
  /// The first `PreviewLimits.text` scalars of the text OCR found (S14).
  public var ocrText: String?
  public var ocrLength: Int
  public var ocrState: OCRState?
  public var picture: PreviewPicture?
  /// The first `PreviewLimits.fileNames` file names, in pasteboard order.
  public var fileNames: [String]
  /// Files in the copy, counted up to `PreviewLimits.fileCountCap + 1`.
  public var fileCount: Int
  /// The folder of the first file.
  public var folder: String?
  /// The page title some browsers copy with a link (`public.url-name`).
  /// Tote never fetches the page: clip content never goes to the network
  /// (AGENTS.md rule 7).
  public var linkTitle: String?
  /// The categories the clip is in.
  public var categoryIDs: Set<ClipCategory.ID>

  public init(
    text: String? = nil, textLength: Int = 0, ocrText: String? = nil, ocrLength: Int = 0,
    ocrState: OCRState? = nil, picture: PreviewPicture? = nil, fileNames: [String] = [],
    fileCount: Int = 0, folder: String? = nil, linkTitle: String? = nil,
    categoryIDs: Set<ClipCategory.ID> = []
  ) {
    self.text = text
    self.textLength = textLength
    self.ocrText = ocrText
    self.ocrLength = ocrLength
    self.ocrState = ocrState
    self.picture = picture
    self.fileNames = fileNames
    self.fileCount = fileCount
    self.folder = folder
    self.linkTitle = linkTitle
    self.categoryIDs = categoryIDs
  }
}

/// Where the preview panel reads a clip's details and writes its
/// categories. A seam of its own, beside `ShelfSource`, so tests drive the
/// panel with a fake. `StoreShelfSource` is the real one.
public protocol ClipPreviewSource: Sendable {
  /// Throws `ClipStoreError.clipNotFound` for a clip that is gone.
  func preview(of clipID: Clip.ID) async throws -> ClipPreviewDetail
  /// Puts the clip in the category (`member`) or takes it out.
  func setCategory(_ categoryID: ClipCategory.ID, member: Bool, clipID: Clip.ID) async throws
}

extension StoreShelfSource: ClipPreviewSource {
  /// Reads the record, then decodes the picture, both off the main actor.
  @concurrent
  public func preview(of clipID: Clip.ID) async throws -> ClipPreviewDetail {
    guard let record = try store.previewRecord(clipID: clipID) else {
      throw ClipStoreError.clipNotFound(clipID)
    }
    var detail = record.detail
    if let source = record.pictureSource {
      try Task.checkCancellation()
      detail.picture = PreviewPictureReader.read(source, byteCount: record.pictureByteCount)
    }
    return detail
  }

  @concurrent
  public func setCategory(_ categoryID: ClipCategory.ID, member: Bool, clipID: Clip.ID)
    async throws
  {
    if member {
      try store.add(clipID: clipID, to: categoryID)
    } else {
      try store.remove(clipID: clipID, from: categoryID)
    }
  }
}
