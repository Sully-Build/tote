import Foundation
import GRDB

/// A clip the user deleted (R6), kept in memory so Undo can put it back
/// exactly: every row of the clip and of each table that points at it
/// (representations, category links, tags, and any such table a later
/// migration adds), plus the blob files it used, which stay on disk until
/// `ClipStore.purge(_:)`.
///
/// It holds clip content. Its description names the id only, so logging it
/// by mistake never writes content (AGENTS.md rule 7).
public struct DeletedClip: Sendable, Equatable, CustomStringConvertible {
  public let id: Clip.ID
  let contentHash: String
  /// `clips` first, then each table with a foreign key to it.
  let tables: [Rows]
  let blobHashes: Set<String>

  struct Rows: Sendable, Equatable {
    let table: String
    /// The column that names the clip (`id` in `clips`).
    let clipColumn: String
    let rows: [[String: DatabaseValue]]
  }

  init(id: Clip.ID, contentHash: String, tables: [Rows], blobHashes: Set<String>) {
    self.id = id
    self.contentHash = contentHash
    self.tables = tables
    self.blobHashes = blobHashes
  }

  public var description: String { "DeletedClip(id: \(id))" }
}

extension ClipStore {
  /// Deletes one clip at once, for a delete the user can undo (R6). The
  /// rows go now (overwritten, `secure_delete`), so search, the count, the
  /// Ctrl+Cmd+number slots and the host never see the clip again; its blob
  /// files stay until `purge(_:)`, so `restore(_:)` can still put it back.
  /// Pinned and favourite clips delete the same way (user decision 3).
  ///
  /// It never touches a file outside Tote's own `blobs/`: a file clip is a
  /// link to the user's file, and a screenshot's own file stays where the
  /// user saved it.
  public func deleteForUndo(id: Clip.ID) throws -> DeletedClip {
    do {
      return try deleteRowsForUndo(id: id)
    } catch {
      // The commit failed: the clip is still stored, so nothing is held.
      heldBlobs.withLock { $0[id] = nil }
      throw error
    }
  }

  private func deleteRowsForUndo(id: Clip.ID) throws -> DeletedClip {
    try deleteThenRemoveBlobs { db in
      guard
        let clip = try Row.fetchOne(db, sql: "SELECT * FROM clips WHERE id = ?", arguments: [id])
      else { throw ClipStoreError.clipNotFound(id) }
      var tables = [DeletedClip.Rows(table: "clips", clipColumn: "id", rows: [Self.values(clip)])]
      for (table, column) in try Self.tablesPointingAtClips(db) {
        let rows = try Row.fetchAll(
          db,
          sql: """
            SELECT * FROM \(table.quotedDatabaseIdentifier)
            WHERE \(column.quotedDatabaseIdentifier) = ?
            """,
          arguments: [id])
        tables.append(.init(table: table, clipColumn: column, rows: rows.map(Self.values)))
      }
      let hashes = Set(
        try String.fetchAll(
          db, sql: "SELECT blob_hash FROM clip_types WHERE clip_id = ? AND blob_hash IS NOT NULL",
          arguments: [id]))
      try db.execute(sql: "DELETE FROM clips WHERE id = ?", arguments: [id])
      heldBlobs.withLock { $0[id] = hashes }
      let deleted = DeletedClip(
        id: id, contentHash: clip["content_hash"], tables: tables, blobHashes: hashes)
      return (deleted, [])
    }
  }

  /// Undo: puts the deleted clip back with its id and time (so in its old
  /// place), pin, favourite, categories, tags, OCR text and data. Returns
  /// the clip's id.
  ///
  /// The user may have copied the same content again inside the undo
  /// window; that copy is the clip now (content is unique). It keeps its
  /// newer time and gets back what the user had marked: pin, favourite and
  /// categories. A category deleted in the window stays deleted.
  ///
  /// Call `purge(_:)` after it too, to end the window; with the clip back,
  /// the purge removes nothing.
  @discardableResult
  public func restore(_ deleted: DeletedClip) throws -> Clip.ID {
    try database.write { db in
      guard let clip = deleted.tables.first?.rows.first else {
        throw ClipStoreError.clipNotFound(deleted.id)
      }
      let target: Clip.ID
      if let again = try Int64.fetchOne(
        db, sql: "SELECT id FROM clips WHERE content_hash = ?", arguments: [deleted.contentHash])
      {
        try db.execute(
          sql: """
            UPDATE clips SET is_pinned = is_pinned OR ?, is_favourite = is_favourite OR ?
            WHERE id = ?
            """,
          arguments: [clip["is_pinned"], clip["is_favourite"], again])
        target = again
      } else {
        try Self.insert(clip, into: "clips", db, orIgnore: false)
        target = deleted.id
      }
      for table in deleted.tables.dropFirst() {
        for var row in table.rows {
          row[table.clipColumn] = target.databaseValue
          do {
            try Self.insert(row, into: table.table, db, orIgnore: true)
          } catch let error as DatabaseError
            where error.extendedResultCode == .SQLITE_CONSTRAINT_FOREIGNKEY
          {
            // Points at a row deleted in the window (a category): skip it.
            continue
          }
        }
      }
      return target
    }
  }

  /// Ends a delete's undo window: removes the blob files the clip used
  /// that no clip uses now and no other pending delete holds. After a
  /// `restore(_:)` the clip uses them again, so nothing goes.
  ///
  /// If the helper stops before this runs, the files are orphans, and the
  /// first sweep of the next launch removes them.
  public func purge(_ deleted: DeletedClip) throws {
    try database.writeWithoutTransaction { db in
      heldBlobs.withLock { $0[deleted.id] = nil }
      let used = Set(
        try String.fetchAll(
          db,
          sql: """
            SELECT DISTINCT blob_hash FROM clip_types
            WHERE blob_hash IN (SELECT value FROM json_each(?))
            """,
          arguments: [Self.jsonArray(Array(deleted.blobHashes))]))
      for hash in deleted.blobHashes.subtracting(used).subtracting(heldHashes()) {
        try? blobs.remove(hash: hash)
      }
    }
  }

  // MARK: rows

  /// Every table with a foreign key to `clips`, and that key's column.
  /// Read from the schema, so a table a later migration adds is deleted
  /// and restored with the clip without a change here.
  private static func tablesPointingAtClips(_ db: Database) throws -> [(String, String)] {
    try Row.fetchAll(
      db,
      sql: """
        SELECT m.name AS table_name, f."from" AS column_name
        FROM sqlite_master AS m JOIN pragma_foreign_key_list(m.name) AS f
        WHERE m.type = 'table' AND f."table" = 'clips'
        ORDER BY m.name
        """
    ).map { ($0["table_name"], $0["column_name"]) }
  }

  private static func values(_ row: Row) -> [String: DatabaseValue] {
    var values: [String: DatabaseValue] = [:]
    for (column, value) in row { values[column] = value }
    return values
  }

  private static func insert(
    _ row: [String: DatabaseValue], into table: String, _ db: Database, orIgnore: Bool
  ) throws {
    let columns = row.keys.sorted()
    try db.execute(
      sql: """
        INSERT \(orIgnore ? "OR IGNORE " : "")INTO \(table.quotedDatabaseIdentifier)
        (\(columns.map(\.quotedDatabaseIdentifier).joined(separator: ", ")))
        VALUES (\(databaseQuestionMarks(count: columns.count)))
        """,
      arguments: StatementArguments(columns.map { row[$0]! }))
  }
}
