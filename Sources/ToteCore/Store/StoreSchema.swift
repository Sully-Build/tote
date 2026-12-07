import GRDB

/// The database schema, as GRDB migrations. A shipped migration is never
/// edited: a change is a new migration appended here, so a user's existing
/// history is moved forward instead of lost.
///
/// A table that holds data of one clip must reference `clips(id)` directly
/// with ON DELETE CASCADE: deleting a clip with Undo (R6) copies and puts
/// back exactly those tables (`ClipStore.deleteForUndo`).
enum StoreSchema {
  static var migrator: DatabaseMigrator {
    var migrator = DatabaseMigrator()
    migrator.registerMigration("v1", migrate: v1)
    migrator.registerMigration("v2-ocr-and-screenshots", migrate: v2OCRAndScreenshots)
    migrator.registerMigration("v3-clip-tags", migrate: v3ClipTags)
    migrator.registerMigration("v4-category-colors", migrate: v4CategoryColors)
    migrator.registerMigration("v5-ocr-retry", migrate: v5OCRRetry)
    migrator.registerMigration("v6-default-categories-seen", migrate: v6DefaultCategoriesSeen)
    return migrator
  }

  private static func v1(_ db: Database) throws {
    try db.create(table: "clips") { t in
      t.autoIncrementedPrimaryKey("id")
      t.column("content_hash", .text).notNull().unique()
      t.column("kind", .text).notNull()
      t.column("text", .text)
      t.column("ocr_text", .text)
      t.column("source_app", .text)
      t.column("source_app_name", .text)
      // Seconds since 1970 as a double: exact round trip, cheap to compare.
      t.column("copied_at", .double).notNull().indexed()
      t.column("is_pinned", .boolean).notNull().defaults(to: false)
      t.column("is_favourite", .boolean).notNull().defaults(to: false)
    }

    // Every pasteboard type of every item of a copy. `item` is the pasteboard
    // item index, `position` the type's place inside that item. Exactly one
    // of `data` (small, inline) and `blob_hash` (large, a file under blobs/)
    // is set.
    try db.create(table: "clip_types") { t in
      t.column("clip_id", .integer).notNull().references("clips", onDelete: .cascade)
      t.column("item", .integer).notNull()
      t.column("position", .integer).notNull()
      t.column("type", .text).notNull()
      t.column("byte_count", .integer).notNull()
      t.column("data", .blob)
      t.column("blob_hash", .text).indexed()
      t.primaryKey(["clip_id", "item", "position"])
      t.check(sql: "(data IS NULL) <> (blob_hash IS NULL)")
    }

    try db.create(table: "categories") { t in
      t.autoIncrementedPrimaryKey("id")
      t.column("name", .text).notNull()
      t.column("position", .integer).notNull()
    }

    try db.create(table: "clip_categories") { t in
      t.column("clip_id", .integer).notNull().references("clips", onDelete: .cascade)
      t.column("category_id", .integer).notNull().indexed()
        .references("categories", onDelete: .cascade)
      t.primaryKey(["clip_id", "category_id"])
    }

    try db.create(table: "settings") { t in
      t.primaryKey("key", .text)
      t.column("value", .blob).notNull()
    }

    // Full-text index over text and OCR text. Kept in step with `clips` by
    // triggers, so no code path can forget to update it. Trigram finds text
    // inside words and in languages without spaces (DESIGN.md section 7).
    try db.create(virtualTable: "clips_fts", using: FTS5()) { t in
      t.synchronize(withTable: "clips")
      t.tokenizer = FTS5TokenizerDescriptor(components: ["trigram"])
      t.column("text")
      t.column("ocr_text")
    }
  }

  /// S14: the OCR queue and the screenshot flag. Image clips stored before
  /// this migration wait for OCR unless they already have OCR text.
  private static func v2OCRAndScreenshots(_ db: Database) throws {
    try db.alter(table: "clips") { t in
      // `OCRState` raw value; NULL for clips that are not images.
      t.add(column: "ocr_state", .text)
      t.add(column: "is_screenshot", .boolean).notNull().defaults(to: false)
    }
    try db.execute(
      sql: """
        UPDATE clips SET ocr_state = CASE WHEN ocr_text IS NULL THEN 'pending' ELSE 'done' END
        WHERE kind = 'image'
        """)
    // The worker asks "next pending clip, newest first" after every image.
    try db.create(
      index: "clips_ocr_pending", on: "clips", columns: ["copied_at"],
      condition: Column("ocr_state") == "pending")
  }

  /// Auto-tags (S5), one row per clip and tag, by `AutoTag` raw value. Not
  /// the user's categories: a tag is computed from content and never shown
  /// as a category chip, and categories are the user's own collections.
  /// The index on `tag` serves a filter such as `@error` (S6).
  private static func v3ClipTags(_ db: Database) throws {
    try db.create(table: "clip_tags") { t in
      t.column("clip_id", .integer).notNull().references("clips", onDelete: .cascade)
      t.column("tag", .text).notNull().indexed()
      t.primaryKey(["clip_id", "tag"])
    }
  }

  /// S12: a category's colour, by `CategoryColor` raw value. NULL is no
  /// colour, which is what every category made before this had.
  private static func v4CategoryColors(_ db: Database) throws {
    try db.alter(table: "categories") { t in
      t.add(column: "color", .text)
    }
  }

  /// S18: one more OCR read at the next launch for a clip whose read failed
  /// for a reason that may pass (`OCRRetry` raw value). Clips that failed
  /// before this version may have failed that way too; the store cannot
  /// tell, so each is owed its one more read.
  private static func v5OCRRetry(_ db: Database) throws {
    try db.alter(table: "clips") { t in
      t.add(column: "ocr_retry", .integer).notNull().defaults(to: OCRRetry.none.rawValue)
    }
    try db.execute(
      sql: "UPDATE clips SET ocr_retry = ? WHERE ocr_state = ?",
      arguments: [OCRRetry.owed.rawValue, OCRState.failed.rawValue])
  }

  /// R5: the ids of the host's default categories Tote has seen. Kept
  /// apart from `categories` (not a column on it), because a default the
  /// user deleted has no category row left and must stay seen. A history
  /// from before this has seen none.
  private static func v6DefaultCategoriesSeen(_ db: Database) throws {
    try db.create(table: "default_categories_seen") { t in
      t.primaryKey("id", .text)
    }
  }
}
