import Foundation
import GRDB

extension ClipStore {
  /// Pasteboard types a card can draw as a picture, as macOS writes them.
  public static let cardImageTypes: [PasteboardType] = [
    "public.png", "public.tiff", "public.jpeg", "public.heic", "com.compuserve.gif",
    "org.webmproject.webp",
  ].map { PasteboardType(rawValue: $0) }

  static let fileURLType = PasteboardType("public.file-url")

  /// The card extras for each clip: the first picture of an image clip,
  /// and the first `fileNameLimit` names and the count of a file clip.
  ///
  /// Reads only what the cards draw, in one read. A copy of thousands of
  /// files has thousands of rows in `clip_types`; reading them all for
  /// every card on the page would make the shelf slow to open.
  public func shelfItems(for clips: [Clip], fileNameLimit: Int) throws -> [ShelfItem] {
    let imageTypes = Self.cardImageTypes.map(\.rawValue)
    let marks = Array(repeating: "?", count: imageTypes.count).joined(separator: ", ")
    return try database.read { db in
      try clips.map { clip in
        var item = ShelfItem(clip: clip)
        switch clip.kind {
        case .image:
          let row = try Row.fetchOne(
            db,
            sql: """
              SELECT data, blob_hash FROM clip_types
              WHERE clip_id = ? AND type IN (\(marks))
              ORDER BY item, position LIMIT 1
              """,
            arguments: StatementArguments([clip.id] + imageTypes))
          if let row {
            if let hash: String = row["blob_hash"] {
              item.image = .file(blobs.url(for: hash))
            } else {
              item.image = .data(row["data"])
            }
          }
        case .file:
          let urls = try Data.fetchAll(
            db,
            sql: """
              SELECT data FROM clip_types
              WHERE clip_id = ? AND type = ? AND data IS NOT NULL
              ORDER BY item, position LIMIT ?
              """,
            arguments: [clip.id, Self.fileURLType.rawValue, fileNameLimit])
          item.fileNames = urls.compactMap(Self.fileName(fromURLData:))
          item.fileCount =
            try Int.fetchOne(
              db,
              sql: "SELECT COUNT(DISTINCT item) FROM clip_types WHERE clip_id = ? AND type = ?",
              arguments: [clip.id, Self.fileURLType.rawValue]) ?? 0
        default:
          break
        }
        return item
      }
    }
  }

  /// `file:///Users/ana/Report%20Final.pdf` gives `Report Final.pdf`.
  static func fileName(fromURLData data: Data) -> String? {
    guard let text = String(data: data.prefix(4_096), encoding: .utf8),
      let url = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines))
    else { return nil }
    let name = url.lastPathComponent
    return name.isEmpty || name == "/" ? nil : name
  }
}
