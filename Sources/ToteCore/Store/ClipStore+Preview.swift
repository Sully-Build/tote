import Foundation
import GRDB

/// One clip's preview details as the store holds them. The picture is
/// still where it is stored (a blob path or inline bytes); the caller
/// decodes it off the store's read.
public struct ClipPreviewRecord: Sendable, Equatable {
  /// Everything but `picture`.
  public var detail: ClipPreviewDetail
  public var pictureSource: ShelfImage?
  public var pictureByteCount: Int
}

extension ClipStore {
  static let urlNameType = PasteboardType("public.url-name")

  /// What the preview panel shows of one clip, read in one transaction and
  /// bounded by `PreviewLimits`: a prefix of the text, never all of it
  /// (SQLite cuts and counts it in C), the first file names and a capped
  /// count, the first picture's location. `nil` for a clip that is gone.
  public func previewRecord(clipID: Clip.ID) throws -> ClipPreviewRecord? {
    let imageTypes = Self.cardImageTypes.map(\.rawValue)
    let marks = Array(repeating: "?", count: imageTypes.count).joined(separator: ", ")
    return try database.read { db in
      guard
        let row = try Row.fetchOne(
          db,
          sql: """
            SELECT kind, substr(text, 1, ?) AS text, length(text) AS text_length,
              substr(ocr_text, 1, ?) AS ocr_text, length(ocr_text) AS ocr_length, ocr_state
            FROM clips WHERE id = ?
            """,
          arguments: [PreviewLimits.text, PreviewLimits.text, clipID])
      else { return nil }

      var detail = ClipPreviewDetail(
        text: row["text"], textLength: row["text_length"] ?? 0, ocrText: row["ocr_text"],
        ocrLength: row["ocr_length"] ?? 0,
        ocrState: (row["ocr_state"] as String?).flatMap(OCRState.init(rawValue:)))
      var pictureSource: ShelfImage?
      var pictureByteCount = 0

      switch ClipKind(rawValue: row["kind"]) {
      case .image:
        if let picture = try Row.fetchOne(
          db,
          sql: """
            SELECT data, blob_hash, byte_count FROM clip_types
            WHERE clip_id = ? AND type IN (\(marks))
            ORDER BY item, position LIMIT 1
            """,
          arguments: StatementArguments([clipID] + imageTypes))
        {
          if let hash: String = picture["blob_hash"] {
            pictureSource = .file(blobs.url(for: hash))
          } else {
            pictureSource = .data(picture["data"])
          }
          pictureByteCount = picture["byte_count"]
        }
      case .file:
        let urls = try Data.fetchAll(
          db,
          sql: """
            SELECT data FROM clip_types
            WHERE clip_id = ? AND type = ? AND data IS NOT NULL
            ORDER BY item, position LIMIT ?
            """,
          arguments: [clipID, Self.fileURLType.rawValue, PreviewLimits.fileNames])
        detail.fileNames = urls.compactMap(Self.fileName(fromURLData:))
        detail.folder = urls.first.flatMap(Self.folder(fromURLData:))
        detail.fileCount =
          try Int.fetchOne(
            db,
            sql: """
              SELECT COUNT(*) FROM (
                SELECT DISTINCT item FROM clip_types WHERE clip_id = ? AND type = ? LIMIT ?)
              """,
            arguments: [clipID, Self.fileURLType.rawValue, PreviewLimits.fileCountCap + 1]) ?? 0
      case .link:
        let title = try Data.fetchOne(
          db,
          sql: """
            SELECT substr(data, 1, ?) FROM clip_types
            WHERE clip_id = ? AND type = ? AND data IS NOT NULL
            ORDER BY item, position LIMIT 1
            """,
          arguments: [PreviewLimits.linkTitleBytes, clipID, Self.urlNameType.rawValue])
        detail.linkTitle = title.flatMap(Self.title(fromPrefix:))
      default:
        break
      }

      detail.categoryIDs = Set(
        try Int64.fetchAll(
          db, sql: "SELECT category_id FROM clip_categories WHERE clip_id = ?",
          arguments: [clipID]))
      return ClipPreviewRecord(
        detail: detail, pictureSource: pictureSource, pictureByteCount: pictureByteCount)
    }
  }

  /// `file:///Users/ana/Shared/a.txt` gives `/Users/ana/Shared`.
  static func folder(fromURLData data: Data) -> String? {
    guard let text = String(data: data.prefix(4_096), encoding: .utf8),
      let url = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines)),
      url.isFileURL
    else { return nil }
    let folder = url.deletingLastPathComponent().path
    return folder.isEmpty ? nil : folder
  }

  /// The first line of a title, from bytes that may end in the middle of
  /// a character (the read stops at a byte limit). Up to 3 bytes are
  /// dropped until the rest is whole UTF-8.
  static func title(fromPrefix data: Data) -> String? {
    for cut in 0...min(3, data.count) {
      guard let text = String(data: data.dropLast(cut), encoding: .utf8) else { continue }
      let line = text.split(whereSeparator: \.isNewline)
        .lazy.map { $0.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty }
      return line
    }
    return nil
  }
}
