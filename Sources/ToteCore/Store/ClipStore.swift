import Foundation
import GRDB

/// The clip history: SQLite through GRDB, plus large data on disk.
///
/// Every change runs inside one database write. GRDB runs writes one at a
/// time, so a sweep can never delete a blob that an insert has written but
/// not yet recorded.
public final class ClipStore: Sendable {
  /// Representations up to this size stay in the database. Larger ones go
  /// to a blob file, so the database stays small and an image crosses stdio
  /// as a path, never as bytes.
  public static let inlineLimit = 16 * 1024

  let database: any DatabaseWriter
  private let blobs: any BlobStore
  private let now: @Sendable () -> Date

  /// Opens (and creates or migrates) the store in `dataDir`: the database
  /// is `dataDir/tote.sqlite`, blobs are under `dataDir/blobs/`.
  public convenience init(dataDir: URL, now: @escaping @Sendable () -> Date = Date.init) throws {
    try FileManager.default.createDirectory(at: dataDir, withIntermediateDirectories: true)
    let pool = try DatabasePool(path: dataDir.appendingPathComponent("tote.sqlite").path)
    let blobs = try DiskBlobStore(folder: dataDir.appendingPathComponent("blobs", isDirectory: true))
    try self.init(database: pool, blobs: blobs, now: now)
  }

  /// A store whose database lives only in memory. For tests and previews.
  public static func inMemory(blobs: any BlobStore, now: @escaping @Sendable () -> Date) throws
    -> ClipStore
  {
    try ClipStore(database: DatabaseQueue(), blobs: blobs, now: now)
  }

  init(database: any DatabaseWriter, blobs: any BlobStore, now: @escaping @Sendable () -> Date)
    throws
  {
    self.database = database
    self.blobs = blobs
    self.now = now
    try StoreSchema.migrator.migrate(database)
  }

  // MARK: clips

  /// Stores a copy. If the same content is already stored, that clip's time
  /// moves to now and nothing else changes (pins, favourites, categories and
  /// OCR text stay).
  @discardableResult
  public func insert(_ newClip: NewClip) throws -> InsertResult {
    guard !newClip.representations.isEmpty else { throw ClipStoreError.emptyClip }
    let hash = ContentHash.ofClip(newClip.representations)
    let copiedAt = now()
    return try database.write { db in
      if let id = try Int64.fetchOne(
        db, sql: "SELECT id FROM clips WHERE content_hash = ?", arguments: [hash])
      {
        try db.execute(
          sql: "UPDATE clips SET copied_at = ? WHERE id = ?",
          arguments: [copiedAt.timeIntervalSince1970, id])
        return InsertResult(clip: try Self.fetchClip(db, id: id)!, isNew: false)
      }

      try db.execute(
        sql: """
          INSERT INTO clips (content_hash, kind, text, source_app, copied_at)
          VALUES (?, ?, ?, ?, ?)
          """,
        arguments: [
          hash, newClip.kind.rawValue, newClip.text, newClip.sourceApp,
          copiedAt.timeIntervalSince1970,
        ])
      let id = db.lastInsertedRowID
      for (position, representation) in newClip.representations.enumerated() {
        var inline: Data? = representation.data
        var blobHash: String?
        if representation.data.count > Self.inlineLimit {
          let dataHash = ContentHash.of(representation.data)
          try blobs.write(representation.data, hash: dataHash)
          inline = nil
          blobHash = dataHash
        }
        try db.execute(
          sql: """
            INSERT INTO clip_types (clip_id, position, type, byte_count, data, blob_hash)
            VALUES (?, ?, ?, ?, ?, ?)
            """,
          arguments: [
            id, position, representation.type, representation.data.count, inline, blobHash,
          ])
      }
      return InsertResult(clip: try Self.fetchClip(db, id: id)!, isNew: true)
    }
  }

  public func clip(id: Clip.ID) throws -> Clip? {
    try database.read { db in try Self.fetchClip(db, id: id) }
  }

  public func clipCount() throws -> Int {
    try database.read { db in try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM clips") ?? 0 }
  }

  // MARK: rows

  private static let clipColumns = """
    id, content_hash, kind, text, ocr_text, source_app, copied_at, is_pinned, is_favourite
    """

  static func fetchClip(_ db: Database, id: Clip.ID) throws -> Clip? {
    try Row.fetchOne(db, sql: "SELECT \(clipColumns) FROM clips WHERE id = ?", arguments: [id])
      .map(clip(from:))
  }

  private static func clip(from row: Row) throws -> Clip {
    let kindName: String = row["kind"]
    guard let kind = ClipKind(rawValue: kindName) else {
      throw DatabaseError(message: "unknown clip kind in row \(row["id"] as Int64)")
    }
    return Clip(
      id: row["id"],
      contentHash: row["content_hash"],
      kind: kind,
      text: row["text"],
      ocrText: row["ocr_text"],
      sourceApp: row["source_app"],
      copiedAt: Date(timeIntervalSince1970: row["copied_at"]),
      isPinned: row["is_pinned"],
      isFavourite: row["is_favourite"]
    )
  }
}
