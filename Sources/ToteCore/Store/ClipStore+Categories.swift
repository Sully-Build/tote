import Foundation
import GRDB

extension ClipStore {
  /// Adds a category after the last one.
  public func createCategory(name: String, color: CategoryColor? = nil) throws -> ClipCategory {
    try database.write { db in
      let position =
        try Int.fetchOne(db, sql: "SELECT COALESCE(MAX(position) + 1, 0) FROM categories") ?? 0
      try db.execute(
        sql: "INSERT INTO categories (name, position, color) VALUES (?, ?, ?)",
        arguments: [name, position, color?.rawValue])
      return ClipCategory(id: db.lastInsertedRowID, name: name, position: position, color: color)
    }
  }

  /// Every category, in shelf order.
  public func categories() throws -> [ClipCategory] {
    try database.read { db in
      try Row.fetchAll(
        db, sql: "SELECT id, name, position, color FROM categories ORDER BY position, id"
      )
      .map {
        ClipCategory(
          id: $0["id"], name: $0["name"], position: $0["position"],
          color: ($0["color"] as String?).flatMap(CategoryColor.init(rawValue:)))
      }
    }
  }

  /// Gives a category a new name. Its id, place and clips stay.
  public func renameCategory(id: ClipCategory.ID, to name: String) throws {
    try database.write { db in
      try db.execute(sql: "UPDATE categories SET name = ? WHERE id = ?", arguments: [name, id])
      if db.changesCount == 0 { throw ClipStoreError.categoryNotFound(id) }
    }
  }

  /// Sets or clears (`nil`) a category's colour.
  public func setCategoryColor(id: ClipCategory.ID, _ color: CategoryColor?) throws {
    try database.write { db in
      try db.execute(
        sql: "UPDATE categories SET color = ? WHERE id = ?", arguments: [color?.rawValue, id])
      if db.changesCount == 0 { throw ClipStoreError.categoryNotFound(id) }
    }
  }

  /// Deletes a category. Its clips stay; only the links go.
  public func deleteCategory(id: ClipCategory.ID) throws {
    try database.write { db in
      try db.execute(sql: "DELETE FROM categories WHERE id = ?", arguments: [id])
      if db.changesCount == 0 { throw ClipStoreError.categoryNotFound(id) }
    }
  }

  /// Puts a clip in a category. Adding it twice is not an error.
  public func add(clipID: Clip.ID, to categoryID: ClipCategory.ID) throws {
    try database.write { db in
      try Self.requireClip(db, clipID)
      try Self.requireCategory(db, categoryID)
      try db.execute(
        sql: "INSERT OR IGNORE INTO clip_categories (clip_id, category_id) VALUES (?, ?)",
        arguments: [clipID, categoryID])
    }
  }

  /// Takes a clip out of a category. The clip stays in the history.
  public func remove(clipID: Clip.ID, from categoryID: ClipCategory.ID) throws {
    try database.write { db in
      try db.execute(
        sql: "DELETE FROM clip_categories WHERE clip_id = ? AND category_id = ?",
        arguments: [clipID, categoryID])
    }
  }

  /// The clips in a category, newest copy first.
  public func clipIDs(in categoryID: ClipCategory.ID) throws -> [Clip.ID] {
    try database.read { db in
      try Int64.fetchAll(
        db,
        sql: """
          SELECT clips.id FROM clips
          JOIN clip_categories ON clip_categories.clip_id = clips.id
          WHERE clip_categories.category_id = ?
          ORDER BY clips.copied_at DESC, clips.id DESC
          """,
        arguments: [categoryID])
    }
  }

  /// The categories a clip is in, in shelf order.
  public func categoryIDs(of clipID: Clip.ID) throws -> [ClipCategory.ID] {
    try database.read { db in
      try Int64.fetchAll(
        db,
        sql: """
          SELECT categories.id FROM categories
          JOIN clip_categories ON clip_categories.category_id = categories.id
          WHERE clip_categories.clip_id = ?
          ORDER BY categories.position, categories.id
          """,
        arguments: [clipID])
    }
  }

  private static func requireClip(_ db: Database, _ id: Clip.ID) throws {
    if try !Bool(exists: db, sql: "SELECT 1 FROM clips WHERE id = ?", id) {
      throw ClipStoreError.clipNotFound(id)
    }
  }

  private static func requireCategory(_ db: Database, _ id: ClipCategory.ID) throws {
    if try !Bool(exists: db, sql: "SELECT 1 FROM categories WHERE id = ?", id) {
      throw ClipStoreError.categoryNotFound(id)
    }
  }
}

extension Bool {
  fileprivate init(exists db: Database, sql: String, _ id: Int64) throws {
    self = try Int.fetchOne(db, sql: sql, arguments: [id]) != nil
  }
}
