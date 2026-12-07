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
    return try deleteThenRemoveBlobs { db in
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
  /// sweep; that is never worse than a missing file.
  private func deleteThenRemoveBlobs<T>(
    _ change: (Database) throws -> (T, Set<String>)
  ) throws -> T {
    try database.writeWithoutTransaction { db in
      var result: (T, Set<String>)?
      try db.inTransaction {
        result = try change(db)
        return .commit
      }
      let (value, unused) = result!
      for hash in unused { try? blobs.remove(hash: hash) }
      return value
    }
  }

  private static func jsonArray(_ strings: [String]) throws -> String {
    String(decoding: try JSONEncoder().encode(strings), as: UTF8.self)
  }
}
