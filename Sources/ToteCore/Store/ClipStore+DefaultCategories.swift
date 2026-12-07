import Foundation
import GRDB

extension ClipStore {
  /// Adds the host's default categories that Tote has not seen before, and
  /// records their ids (R5, `DefaultCategoryPlan`). Returns the ids of the
  /// defaults added as categories, in list order.
  ///
  /// One write: the record of seen ids and the categories change together
  /// or not at all, so a failed write cannot leave a default added but not
  /// recorded (it would be added again at the next start) or recorded but
  /// not added (it would never show).
  ///
  /// Clear history deletes clips only, so the record stays with the
  /// categories (FIX). A damaged database replaced by a new one (S18)
  /// starts with no record, and the defaults are added again.
  @discardableResult
  public func addDefaultCategories(_ defaults: [HostDefaultCategory]) throws -> [String] {
    try database.write { db in
      let seen = try Self.seenDefaultCategoryIDs(db)
      let existing = try Row.fetchAll(db, sql: "SELECT id, name, position FROM categories")
        .map { ClipCategory(id: $0["id"], name: $0["name"], position: $0["position"]) }
      var position =
        try Int.fetchOne(db, sql: "SELECT COALESCE(MAX(position) + 1, 0) FROM categories") ?? 0
      var added: [String] = []
      for step in DefaultCategoryPlan.steps(for: defaults, seen: seen, existing: existing) {
        switch step {
        case .add(let entry):
          try db.execute(
            sql: "INSERT INTO categories (name, position, color) VALUES (?, ?, ?)",
            arguments: [entry.name, position, entry.color.rawValue])
          position += 1
          try Self.recordDefaultCategory(db, entry.id)
          added.append(entry.id)
        case .record(let id):
          try Self.recordDefaultCategory(db, id)
        }
      }
      return added
    }
  }

  /// The ids of every default category Tote has seen.
  public func seenDefaultCategoryIDs() throws -> Set<String> {
    try database.read { db in try Self.seenDefaultCategoryIDs(db) }
  }

  private static func seenDefaultCategoryIDs(_ db: Database) throws -> Set<String> {
    Set(try String.fetchAll(db, sql: "SELECT id FROM default_categories_seen"))
  }

  private static func recordDefaultCategory(_ db: Database, _ id: String) throws {
    try db.execute(
      sql: "INSERT OR IGNORE INTO default_categories_seen (id) VALUES (?)", arguments: [id])
  }
}
