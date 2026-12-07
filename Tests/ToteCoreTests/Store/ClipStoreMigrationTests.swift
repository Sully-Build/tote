import Foundation
import GRDB
import Testing

@testable import ToteCore

@Suite struct ClipStoreMigrationTests {
  /// DESIGN.md section 7 depends on this: without the trigram tokenizer,
  /// search inside words and in languages without spaces does not work.
  @Test func builtInSQLiteHasFTS5WithTheTrigramTokenizer() throws {
    let db = try DatabaseQueue()
    let matches = try db.write { db in
      try db.execute(sql: "CREATE VIRTUAL TABLE t USING fts5(body, tokenize='trigram')")
      try db.execute(
        sql: "INSERT INTO t(body) VALUES ('enumerable properties'), ('東京タワーに行く'), ('café au lait')")
      return try [
        "properti", "京タワ", "AFÉ",
      ].map { term in
        try String.fetchAll(
          db, sql: "SELECT body FROM t WHERE t MATCH ?", arguments: ["\"\(term)\""])
      }
    }
    #expect(matches == [["enumerable properties"], ["東京タワーに行く"], ["café au lait"]])
  }

  @Test func openingAnEmptyDataFolderCreatesTheDatabaseTheBlobFolderAndEveryTable() throws {
    let folder = try StoreFixtures.temporaryFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let dataDir = folder.appendingPathComponent("tote", isDirectory: true)

    do { _ = try ClipStore(dataDir: dataDir) }

    #expect(FileManager.default.fileExists(atPath: dataDir.appendingPathComponent("blobs").path))
    let tables = try Self.tableNames(in: dataDir.appendingPathComponent("tote.sqlite"))
    for table in [
      "clips", "clip_types", "categories", "clip_categories", "settings", "clips_fts", "clip_tags",
    ] {
      #expect(tables.contains(table), "missing table \(table)")
    }
  }

  @Test func aZeroByteDatabaseFileIsMigratedLikeANewOne() throws {
    let folder = try StoreFixtures.temporaryFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    FileManager.default.createFile(
      atPath: folder.appendingPathComponent("tote.sqlite").path, contents: Data())

    let store = try ClipStore(dataDir: folder)

    #expect(try store.clipCount() == 0)
    #expect(try Self.tableNames(in: folder.appendingPathComponent("tote.sqlite")).contains("clips"))
  }

  @Test func reopeningTheStoreKeepsItsClipsAndRunsNoMigrationTwice() throws {
    let folder = try StoreFixtures.temporaryFolder()
    defer { try? FileManager.default.removeItem(at: folder) }

    let firstID = try ClipStore(dataDir: folder).insert(StoreFixtures.text("kept across launches"))
      .clip.id
    let reopened = try ClipStore(dataDir: folder)

    #expect(try reopened.clip(id: firstID)?.text == "kept across launches")
    #expect(try reopened.clipCount() == 1)
  }

  /// S12 adds the category colour. A history made before it keeps its
  /// categories, their order and their clips, with no colour.
  @Test func categoriesMadeBeforeColoursExistedKeepEverythingAndHaveNoColour() throws {
    let folder = try StoreFixtures.temporaryFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let file = folder.appendingPathComponent("tote.sqlite")
    do {
      let old = try DatabaseQueue(path: file.path)
      try StoreSchema.migrator.migrate(old, upTo: "v3-clip-tags")
      try old.write { db in
        try db.execute(sql: "INSERT INTO categories (name, position) VALUES ('Kept', 0)")
      }
    }

    let categories = try ClipStore(dataDir: folder).categories()

    #expect(categories == [ClipCategory(id: 1, name: "Kept", position: 0, color: nil)])
  }

  private static func tableNames(in file: URL) throws -> Set<String> {
    let db = try DatabaseQueue(path: file.path)
    return try db.read { db in
      Set(try String.fetchAll(db, sql: "SELECT name FROM sqlite_master WHERE type = 'table'"))
    }
  }
}
