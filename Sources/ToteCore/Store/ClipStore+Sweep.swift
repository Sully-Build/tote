import Foundation
import GRDB

extension ClipStore {
  /// Deletes clips last copied longer ago than `retention` allows. Pinned
  /// and favourite clips are never deleted. Then removes blob files that no
  /// clip uses any more, including ones a crash left behind.
  ///
  /// - Returns: the number of clips deleted.
  @discardableResult
  public func sweep(retention: Retention) throws -> Int {
    let cutoff = retention.days.map { now().addingTimeInterval(-Double($0) * 86_400) }
    return try deleteThenRemoveBlobs(bulk: true) { db in
      var deleted = 0
      if let cutoff {
        try db.execute(
          sql: """
            DELETE FROM clips
            WHERE copied_at < ? AND is_pinned = 0 AND is_favourite = 0
            """,
          arguments: [cutoff.timeIntervalSince1970])
        deleted = db.changesCount
      }
      let used = try Set(
        String.fetchAll(
          db, sql: "SELECT DISTINCT blob_hash FROM clip_types WHERE blob_hash IS NOT NULL"))
      return (deleted, try self.blobs.allHashes().subtracting(used))
    }
  }

  /// Clear history (DESIGN.md decision 24): deletes every clip that is not
  /// pinned or favourite, whatever its age, with its category links and
  /// tags, then every blob no kept clip uses. Pinned and favourite clips
  /// are what the user marked to keep (questions.md Q6), so they stay, and
  /// so do the categories.
  ///
  /// - Returns: the number of clips deleted.
  @discardableResult
  public func clearHistory() throws -> Int {
    try deleteThenRemoveBlobs(bulk: true) { db in
      try db.execute(sql: "DELETE FROM clips WHERE is_pinned = 0 AND is_favourite = 0")
      let deleted = db.changesCount
      let used = try Set(
        String.fetchAll(
          db, sql: "SELECT DISTINCT blob_hash FROM clip_types WHERE blob_hash IS NOT NULL"))
      return (deleted, try self.blobs.allHashes().subtracting(used))
    }
  }

  /// Deletes one clip, its category links and any blob no other clip uses.
  public func deleteClip(id: Clip.ID) throws {
    try deleteThenRemoveBlobs { db in
      let hashes = try String.fetchAll(
        db, sql: "SELECT blob_hash FROM clip_types WHERE clip_id = ? AND blob_hash IS NOT NULL",
        arguments: [id])
      try db.execute(sql: "DELETE FROM clips WHERE id = ?", arguments: [id])
      if db.changesCount == 0 { throw ClipStoreError.clipNotFound(id) }
      let stillUsed = try Set(
        String.fetchAll(
          db,
          sql:
            "SELECT DISTINCT blob_hash FROM clip_types WHERE blob_hash IN (SELECT value FROM json_each(?))",
          arguments: [Self.jsonArray(hashes)]))
      return ((), Set(hashes).subtracting(stillUsed))
    }
  }

  /// Runs `change` in a transaction, then removes the blobs it names, only
  /// after the commit. Both steps run on the writer, one write at a time, so
  /// no insert can store the same bytes in between and lose its file. Blobs
  /// go after the commit so a failed commit never leaves a row pointing at a
  /// removed file. A blob that fails to go stays as an orphan for the next
  /// sweep; that is never worse than a missing file. A blob a pending
  /// delete holds for Undo (R6) stays until that delete's `purge`.
  ///
  /// Then the full-text index is cleaned (`IndexCleanup.optimize` only) and
  /// the WAL is emptied (`truncateLog`), so the deleted rows, which
  /// `secure_delete` overwrote in the database, are not kept in older page
  /// images there either.
  ///
  /// `bulk` (sweep, Clear history): FTS5 secure-delete costs a rewrite of
  /// index pages per row, about 10 x slower for 25,000 rows than one
  /// `optimize` after them (R6 review round 1, measured: 1.1 s against
  /// 0.12 s), so it is paused for the change and the index is optimized
  /// once instead. A single delete keeps secure-delete (under 1 ms).
  func deleteThenRemoveBlobs<T>(
    bulk: Bool = false, _ change: (Database) throws -> (T, Set<String>)
  ) throws -> T {
    try database.writeWithoutTransaction { db in
      var result: (T, Set<String>)?
      var changed = false
      let pause = bulk && indexCleanup == .secureDelete
      try db.inTransaction {
        if pause { try Self.setIndexSecureDelete(false, db) }
        let before = db.totalChangesCount
        result = try change(db)
        changed = db.totalChangesCount != before
        if pause { try Self.setIndexSecureDelete(true, db) }
        return .commit
      }
      let (value, unused) = result!
      for hash in unused.subtracting(heldHashes()) { try? blobs.remove(hash: hash) }
      // Without secure-delete, the index keeps the deleted text until a
      // merge (review round 1, finding 1). Only after a change that
      // deleted something: an hourly sweep that deletes nothing must not
      // rewrite the whole index.
      if changed, indexCleanup == .optimize || pause {
        try? Self.optimizeIndex(db)
      }
      _ = try? db.checkpoint(.truncate)
      return value
    }
  }

  /// Every blob hash a pending delete holds.
  func heldHashes() -> Set<String> {
    heldBlobs.withLock { $0.values.reduce(into: Set()) { $0.formUnion($1) } }
  }

  static func jsonArray(_ strings: [String]) throws -> String {
    String(decoding: try JSONEncoder().encode(strings), as: UTF8.self)
  }
}
