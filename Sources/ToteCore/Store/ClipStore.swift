import Foundation
import GRDB
import os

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
  let blobs: any BlobStore
  let now: @Sendable () -> Date
  /// Blob hashes of clips deleted with Undo (R6), by clip, until their
  /// undo window ends (`purge`). Sweeps and Clear history leave them, or
  /// Undo would bring back a clip whose image is gone. Changed only inside
  /// database writes, so it moves in step with the rows.
  let heldBlobs = OSAllocatedUnfairLock<[Clip.ID: Set<String>]>(initialState: [:])

  /// The database file in the data folder.
  public static let databaseFileName = "tote.sqlite"

  /// Opens (and creates or migrates) the store in `dataDir`: the database
  /// is `dataDir/tote.sqlite`, blobs are under `dataDir/blobs/`.
  public convenience init(dataDir: URL, now: @escaping @Sendable () -> Date = Date.init) throws {
    try FileManager.default.createDirectory(at: dataDir, withIntermediateDirectories: true)
    let pool = try DatabasePool(
      path: dataDir.appendingPathComponent(Self.databaseFileName).path,
      configuration: Self.configuration)
    let blobs = try DiskBlobStore(
      folder: dataDir.appendingPathComponent("blobs", isDirectory: true))
    try self.init(database: pool, blobs: blobs, now: now)
  }

  /// A store whose database lives only in memory. For tests and previews.
  public static func inMemory(blobs: any BlobStore, now: @escaping @Sendable () -> Date) throws
    -> ClipStore
  {
    try ClipStore(database: DatabaseQueue(configuration: configuration), blobs: blobs, now: now)
  }

  init(database: any DatabaseWriter, blobs: any BlobStore, now: @escaping @Sendable () -> Date)
    throws
  {
    self.database = database
    self.blobs = blobs
    self.now = now
    try StoreSchema.migrator.migrate(database)
    wipeFreedPagesOnce()
  }

  /// Every connection overwrites what it deletes (`secure_delete`, user
  /// decision 4, audit item 13). Without it SQLite only unlinks a deleted
  /// row: the text of a deleted, cleared or expired clip stays in the file's
  /// free pages, and anyone with a copy of the file can read it back.
  static var configuration: Configuration {
    var configuration = Configuration()
    configuration.prepareDatabase { db in
      try db.execute(sql: "PRAGMA secure_delete = ON")
    }
    return configuration
  }

  /// Set once the free pages of a history written before `secure_delete`
  /// were wiped.
  static let freedPagesWipedKey = "store.freedPagesWiped"

  /// A history written before `secure_delete` was on still holds the text
  /// of clips deleted then, in its free pages. VACUUM rewrites the file
  /// without them, once (a new history pays only for an empty file). A
  /// failure (a full disk) leaves the flag unset, so the next launch tries
  /// again; it never stops the store from opening.
  private func wipeFreedPagesOnce() {
    guard (try? setting(Bool.self, forKey: Self.freedPagesWipedKey)) != true else { return }
    do {
      try database.vacuum()
      truncateLog()
      try setSetting(true, forKey: Self.freedPagesWipedKey)
    } catch {
      return
    }
  }

  /// Copies the WAL into the database file and empties it. The WAL keeps
  /// old page images, deleted text included, until it is reset; a delete
  /// is only gone from disk once this has run. Best effort: a reader in
  /// the middle of a read makes it fail, and the next one catches up.
  func truncateLog() {
    _ = try? database.writeWithoutTransaction { db in try db.checkpoint(.truncate) }
  }

  // MARK: clips

  /// Stores a copy. If the same content is already stored, that clip's time
  /// moves to now and nothing else changes (pins, favourites, categories,
  /// OCR text and state, and the screenshot flag stay).
  ///
  /// A new image clip waits for OCR (`OCRState.pending`).
  ///
  /// A copy with a type in `PasteboardType.neverStored` (AGENTS.md rule 6)
  /// is refused before anything is written. Capture skips these first; this
  /// second check means a caller that skips the filter still stores
  /// nothing. It uses the same list as capture, so the two never disagree.
  @discardableResult
  public func insert(_ newClip: NewClip) throws -> InsertResult {
    for item in newClip.items {
      if let marker = item.first(where: { PasteboardType.neverStored.contains($0.type) }) {
        throw ClipStoreError.neverStoredType(marker.type)
      }
    }
    // An item with no data has nothing to paste back.
    let items = newClip.items.filter { !$0.isEmpty }
    guard !items.isEmpty else { throw ClipStoreError.emptyClip }
    let hash = ContentHash.ofClip(items)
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
          INSERT INTO clips (
            content_hash, kind, text, source_app, source_app_name, copied_at, ocr_state,
            is_screenshot)
          VALUES (?, ?, ?, ?, ?, ?, ?, ?)
          """,
        arguments: [
          hash, newClip.kind.rawValue, newClip.text, newClip.sourceApp, newClip.sourceAppName,
          copiedAt.timeIntervalSince1970,
          newClip.kind == .image ? OCRState.pending.rawValue : nil, newClip.isScreenshot,
        ])
      let id = db.lastInsertedRowID
      for (itemIndex, item) in items.enumerated() {
        for (position, representation) in item.enumerated() {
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
              INSERT INTO clip_types (clip_id, item, position, type, byte_count, data, blob_hash)
              VALUES (?, ?, ?, ?, ?, ?, ?)
              """,
            arguments: [
              id, itemIndex, position, representation.type.rawValue, representation.data.count,
              inline,
              blobHash,
            ])
        }
      }
      // Sorted so the rows are written in the same order on every run.
      for tag in newClip.tags.map(\.rawValue).sorted() {
        try db.execute(
          sql: "INSERT INTO clip_tags (clip_id, tag) VALUES (?, ?)", arguments: [id, tag])
      }
      return InsertResult(clip: try Self.fetchClip(db, id: id)!, isNew: true)
    }
  }

  public func clip(id: Clip.ID) throws -> Clip? {
    try database.read { db in try Self.fetchClip(db, id: id) }
  }

  public func setPinned(_ pinned: Bool, clipID: Clip.ID) throws {
    try updateClip(clipID, sql: "UPDATE clips SET is_pinned = ? WHERE id = ?", pinned)
  }

  public func setFavourite(_ favourite: Bool, clipID: Clip.ID) throws {
    try updateClip(clipID, sql: "UPDATE clips SET is_favourite = ? WHERE id = ?", favourite)
  }

  /// Records what OCR (S14) read in an image clip, so search finds it.
  /// For an image clip this also ends its OCR wait (`OCRState.done`), so the
  /// OCR worker does not read the image again and overwrite this text.
  /// `recordOCR(_:clipID:)` is the worker's way in; both leave the same state.
  public func setOCRText(_ text: String?, clipID: Clip.ID) throws {
    try updateClip(
      clipID,
      sql: """
        UPDATE clips SET ocr_text = ?,
          ocr_state = CASE WHEN kind = 'image' THEN 'done' ELSE ocr_state END
        WHERE id = ?
        """,
      text)
  }

  private func updateClip(_ id: Clip.ID, sql: String, _ value: (any DatabaseValueConvertible)?)
    throws
  {
    try database.write { db in
      try db.execute(sql: sql, arguments: [value, id])
      if db.changesCount == 0 { throw ClipStoreError.clipNotFound(id) }
    }
  }

  public func clipCount() throws -> Int {
    try database.read { db in try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM clips") ?? 0 }
  }

  // MARK: rows

  static let clipColumns = """
    id, content_hash, kind, text, ocr_text, ocr_state, source_app, source_app_name, copied_at,
    is_pinned, is_favourite, is_screenshot
    """

  /// `clipColumns`, with `text` and `ocr_text` cut to `textPrefix`
  /// unicode scalars when it is set. SQLite's `substr` counts characters
  /// of UTF-8 text as code points, which are unicode scalars.
  static func clipColumns(textPrefix: Int?) -> String {
    guard let textPrefix else { return clipColumns }
    let limit = max(0, textPrefix)
    return """
      id, content_hash, kind, substr(text, 1, \(limit)) AS text,
      substr(ocr_text, 1, \(limit)) AS ocr_text, ocr_state, source_app, source_app_name,
      copied_at, is_pinned, is_favourite, is_screenshot
      """
  }

  static func fetchClip(_ db: Database, id: Clip.ID) throws -> Clip? {
    try Row.fetchOne(db, sql: "SELECT \(clipColumns) FROM clips WHERE id = ?", arguments: [id])
      .map(clip(from:))
  }

  static func clip(from row: Row) throws -> Clip {
    let kindName: String = row["kind"]
    guard let kind = ClipKind(rawValue: kindName) else {
      throw DatabaseError(message: "unknown clip kind in row \(row["id"] as Int64)")
    }
    let ocrStateName: String? = row["ocr_state"]
    let ocrState = try ocrStateName.map { name in
      guard let state = OCRState(rawValue: name) else {
        throw DatabaseError(message: "unknown OCR state in row \(row["id"] as Int64)")
      }
      return state
    }
    return Clip(
      id: row["id"],
      contentHash: row["content_hash"],
      kind: kind,
      text: row["text"],
      ocrText: row["ocr_text"],
      ocrState: ocrState,
      sourceApp: row["source_app"],
      sourceAppName: row["source_app_name"],
      copiedAt: Date(timeIntervalSince1970: row["copied_at"]),
      isPinned: row["is_pinned"],
      isFavourite: row["is_favourite"],
      isScreenshot: row["is_screenshot"]
    )
  }
}

// MARK: - reads

extension ClipStore {
  /// The newest copies first. The shelf and Ctrl+Cmd+0-9 read this.
  public func recentClips(limit: Int) throws -> [Clip] {
    try database.read { db in
      try Row.fetchAll(
        db,
        sql: "SELECT \(Self.clipColumns) FROM clips ORDER BY copied_at DESC, id DESC LIMIT ?",
        arguments: [limit]
      ).map(Self.clip(from:))
    }
  }

  /// Every pasteboard type of a clip, item by item, each in pasteboard order.
  public func representations(clipID: Clip.ID) throws -> [StoredRepresentation] {
    try database.read { db in
      try Row.fetchAll(
        db,
        sql: """
          SELECT item, type, byte_count, data, blob_hash FROM clip_types
          WHERE clip_id = ? ORDER BY item, position
          """,
        arguments: [clipID]
      ).map { row in
        let content: StoredRepresentation.Content
        if let hash: String = row["blob_hash"] {
          content = .blob(hash: hash, url: blobs.url(for: hash))
        } else {
          content = .inline(row["data"])
        }
        return StoredRepresentation(
          item: row["item"], type: PasteboardType(rawValue: row["type"]),
          byteCount: row["byte_count"], content: content)
      }
    }
  }

  /// The auto-tags stored with a clip. Empty for an unknown clip. A tag name
  /// this version does not know (written by a newer Tote) is left out.
  public func tags(of clipID: Clip.ID) throws -> Set<AutoTag> {
    try database.read { db in
      Set(
        try String.fetchAll(
          db, sql: "SELECT tag FROM clip_tags WHERE clip_id = ?", arguments: [clipID]
        ).compactMap(AutoTag.init(rawValue:)))
    }
  }

  /// The bytes of one representation, from the database or the blob file.
  public func data(of representation: StoredRepresentation) throws -> Data {
    switch representation.content {
    case .inline(let data): data
    case .blob(let hash, _): try blobs.read(hash: hash)
    }
  }
}
