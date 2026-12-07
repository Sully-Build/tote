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
  /// The full-text index is cleaned right after the commit (when it needs
  /// an `optimize`, see `commitDelete`), and at the end the WAL is emptied
  /// (`truncateLog`), so the deleted rows, which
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
      let committed = try commitDelete(db, bulk: bulk, change)
      // Before the blob files: removing many images can take seconds, and
      // the helper may exit in that time (review round 2, finding 1).
      if committed.needsOptimize { Self.optimizeIndexAndClearMarker(db) }
      for hash in committed.unused.subtracting(heldHashes()) { try? blobs.remove(hash: hash) }
      _ = try? db.checkpoint(.truncate)
      return committed.value
    }
  }

  /// The commit step of `deleteThenRemoveBlobs`: runs `change` in one
  /// transaction. When the index will need an `optimize` (a bulk delete,
  /// or any delete without FTS5 secure-delete) that changed rows, the
  /// transaction also writes `indexNeedsOptimizeKey`. So if the helper
  /// exits before the `optimize` (`StdioHost` exits without waiting for
  /// the worker), the marker is in the file, and the after-hello job of
  /// the next launch optimizes (`optimizeIndexIfPending`). The marker
  /// goes only with a successful `optimize`.
  func commitDelete<T>(
    _ db: Database, bulk: Bool, _ change: (Database) throws -> (T, Set<String>)
  ) throws -> (value: T, unused: Set<String>, needsOptimize: Bool) {
    var result: (T, Set<String>)?
    var needsOptimize = false
    let pause = bulk && indexCleanup == .secureDelete
    try db.inTransaction {
      if pause { try Self.setIndexSecureDelete(false, db) }
      let before = db.totalChangesCount
      result = try change(db)
      // Only after a change that deleted something: an hourly sweep that
      // deletes nothing must not rewrite the whole index.
      needsOptimize = db.totalChangesCount != before && (pause || indexCleanup == .optimize)
      if pause { try Self.setIndexSecureDelete(true, db) }
      if needsOptimize {
        try db.execute(
          sql: """
            INSERT INTO settings (key, value) VALUES (?, ?)
            ON CONFLICT(key) DO UPDATE SET value = excluded.value
            """,
          arguments: [Self.indexNeedsOptimizeKey, try JSONEncoder().encode(true)])
      }
      return .commit
    }
    let (value, unused) = result!
    return (value, unused, needsOptimize)
  }

  /// Set in the same transaction as a delete whose index entries only an
  /// `optimize` removes; cleared in the same transaction as that
  /// `optimize`.
  static let indexNeedsOptimizeKey = "store.indexNeedsOptimize"

  /// `optimize`, and the marker goes with it, in one transaction. A
  /// failure keeps the marker for the next launch.
  static func optimizeIndexAndClearMarker(_ db: Database) {
    try? db.inTransaction {
      try optimizeIndex(db)
      try db.execute(sql: "DELETE FROM settings WHERE key = ?", arguments: [indexNeedsOptimizeKey])
      return .commit
    }
  }

  /// A delete's `optimize` that did not run (the helper exited first):
  /// runs it now. The after-hello worker job calls it at every launch;
  /// with no marker it only reads one row.
  func optimizeIndexIfPending() {
    guard (try? setting(Bool.self, forKey: Self.indexNeedsOptimizeKey)) == true else { return }
    database.writeWithoutTransaction { db in Self.optimizeIndexAndClearMarker(db) }
    truncateLog()
  }

  /// Every blob hash a pending delete holds.
  func heldHashes() -> Set<String> {
    heldBlobs.withLock { $0.values.reduce(into: Set()) { $0.formUnion($1) } }
  }

  static func jsonArray(_ strings: [String]) throws -> String {
    String(decoding: try JSONEncoder().encode(strings), as: UTF8.self)
  }
}
