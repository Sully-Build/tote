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
  /// every card on the page would make the shelf slow to open. So the
  /// count stops at `fileCountCap + 1` rows: a copy of 100,000 files reads
  /// as "10,000+ files" (S10 review, finding 2).
  public func shelfItems(
    for clips: [Clip], fileNameLimit: Int, fileCountCap: Int = ShelfCard.fileCountCap
  ) throws -> [ShelfItem] {
    let imageTypes = Self.cardImageTypes.map(\.rawValue)
    let marks = Array(repeating: "?", count: imageTypes.count).joined(separator: ", ")
    return try database.read { db in
      let categories = try Self.categoryIDs(db, of: clips.map(\.id))
      let tags = try Self.tags(db, of: clips.map(\.id))
      return try clips.map { clip in
        var item = ShelfItem(
          clip: clip, categoryIDs: categories[clip.id] ?? [], tags: tags[clip.id] ?? [])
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
          item.firstFileURL = urls.lazy.compactMap(Self.fileURL(fromURLData:)).first
          item.fileCount =
            try Int.fetchOne(
              db,
              sql: """
                SELECT COUNT(*) FROM (
                  SELECT DISTINCT item FROM clip_types WHERE clip_id = ? AND type = ? LIMIT ?)
                """,
              arguments: [clip.id, Self.fileURLType.rawValue, fileCountCap + 1]) ?? 0
        default:
          break
        }
        return item
      }
    }
  }

  /// Clip ids per category read. SQLite refuses a statement with more
  /// bound arguments than its limit (32,766 by default), and a refresh
  /// reloads every card the user has scrolled to, so the ids go in chunks.
  static let categoryChunk = 500

  /// The categories of every clip on a page, in shelf order: one query per
  /// `categoryChunk` cards, never one per card. A clip is in one chunk, so
  /// ordering inside each chunk keeps its own list in shelf order.
  private static func categoryIDs(_ db: Database, of clipIDs: [Clip.ID]) throws
    -> [Clip.ID: [ClipCategory.ID]]
  {
    var result: [Clip.ID: [ClipCategory.ID]] = [:]
    for start in stride(from: 0, to: clipIDs.count, by: categoryChunk) {
      let chunk = clipIDs[start..<min(start + categoryChunk, clipIDs.count)]
      let marks = Array(repeating: "?", count: chunk.count).joined(separator: ", ")
      let rows = try Row.fetchAll(
        db,
        sql: """
          SELECT clip_categories.clip_id, clip_categories.category_id FROM clip_categories
          JOIN categories ON categories.id = clip_categories.category_id
          WHERE clip_categories.clip_id IN (\(marks))
          ORDER BY categories.position, categories.id
          """,
        arguments: StatementArguments(Array(chunk)))
      for row in rows {
        result[row[0], default: []].append(row[1])
      }
    }
    return result
  }

  /// The auto-tags of every clip on a page (item R13: the card labels), in
  /// `categoryChunk` chunks for the same reason as `categoryIDs`. A tag
  /// name this version does not know (a newer Tote wrote it) is left out.
  private static func tags(_ db: Database, of clipIDs: [Clip.ID]) throws
    -> [Clip.ID: Set<AutoTag>]
  {
    var result: [Clip.ID: Set<AutoTag>] = [:]
    for start in stride(from: 0, to: clipIDs.count, by: categoryChunk) {
      let chunk = clipIDs[start..<min(start + categoryChunk, clipIDs.count)]
      let marks = Array(repeating: "?", count: chunk.count).joined(separator: ", ")
      let rows = try Row.fetchAll(
        db, sql: "SELECT clip_id, tag FROM clip_tags WHERE clip_id IN (\(marks))",
        arguments: StatementArguments(Array(chunk)))
      for row in rows {
        guard let tag = AutoTag(rawValue: row[1]) else { continue }
        result[row[0], default: []].insert(tag)
      }
    }
    return result
  }

  /// `file:///Users/ana/Report%20Final.pdf` as a URL; `nil` for anything
  /// that is not a file URL (only a file has a picture to make).
  static func fileURL(fromURLData data: Data) -> URL? {
    guard let text = String(data: data.prefix(4_096), encoding: .utf8),
      let url = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines)),
      url.isFileURL, !url.path.isEmpty
    else { return nil }
    return url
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
