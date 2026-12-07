import Foundation
import GRDB
import Testing

@testable import ToteCore

/// Deleting one clip with Undo (R6). The rows go at once; the blob files
/// stay until the undo window ends (`purge`), so Undo can put back the
/// whole clip: its pin, favourite, categories, tags, OCR text and place.
@Suite struct ClipStoreDeleteTests {
  let clock = ManualClock()
  let blobs = FakeBlobStore()

  static let plainText = PasteboardType("public.utf8-plain-text")

  struct Marks: Sendable, CustomTestStringConvertible {
    let pinned: Bool
    let favourite: Bool
    var testDescription: String { "pinned \(pinned), favourite \(favourite)" }
  }

  static let marks = [
    Marks(pinned: false, favourite: false), Marks(pinned: true, favourite: false),
    Marks(pinned: false, favourite: true), Marks(pinned: true, favourite: true),
  ]

  /// Pinned and favourite clips delete the same way (user decision 3).
  @Test(arguments: marks)
  func aDeletedClipIsGoneFromEveryRead(marks: Marks) throws {
    let store = try StoreFixtures.inMemoryStore(clock: clock, blobs: blobs)
    let kept = try store.insert(StoreFixtures.text("kept words")).clip.id
    var tagged = StoreFixtures.text("TypeError: gone words")
    tagged.tags = [.error]
    let id = try store.insert(tagged).clip.id
    try store.setPinned(marks.pinned, clipID: id)
    try store.setFavourite(marks.favourite, clipID: id)
    let category = try store.createCategory(name: "Work")
    try store.add(clipID: id, to: category.id)

    let deleted = try store.deleteForUndo(id: id)

    #expect(deleted.id == id)
    #expect(try store.clip(id: id) == nil)
    #expect(try store.clipCount() == 1)
    #expect(try store.recentClips(limit: 10).map(\.id) == [kept])
    #expect(try store.search(.parse("gone"), limit: 10).clips.isEmpty)
    #expect(try store.clipIDs(in: category.id).isEmpty)
    #expect(try store.tags(of: id).isEmpty)
    #expect(try store.representations(clipID: id).isEmpty)
  }

  /// Undo puts back the same clip: id, time (so its place in the row),
  /// pin, favourite, categories, tags, OCR text and every representation.
  @Test(arguments: marks)
  func restoringPutsBackTheWholeClip(marks: Marks) throws {
    let store = try StoreFixtures.inMemoryStore(clock: clock, blobs: blobs)
    let older = try store.insert(StoreFixtures.text("older")).clip.id
    clock.advance(seconds: 60)
    var image = StoreFixtures.image(bytes: 50_000)
    image.items[0].append(.init(type: Self.plainText, data: Data("caption".utf8)))
    image.text = "caption"
    image.tags = [.code]
    image.isScreenshot = true
    let id = try store.insert(image).clip.id
    try store.recordOCR(.read("invoice total"), clipID: id)
    try store.setPinned(marks.pinned, clipID: id)
    try store.setFavourite(marks.favourite, clipID: id)
    let work = try store.createCategory(name: "Work")
    let home = try store.createCategory(name: "Home")
    try store.add(clipID: id, to: work.id)
    try store.add(clipID: id, to: home.id)
    clock.advance(seconds: 60)
    let newer = try store.insert(StoreFixtures.text("newer")).clip.id
    let before = try store.clip(id: id)
    let representationsBefore = try store.representations(clipID: id).map { try store.data(of: $0) }

    let deleted = try store.deleteForUndo(id: id)
    let restored = try store.restore(deleted)
    try store.purge(deleted)

    #expect(restored == id)
    #expect(try store.clip(id: id) == before)
    #expect(try store.recentClips(limit: 10).map(\.id) == [newer, id, older])
    #expect(try store.clipIDs(in: work.id) == [id])
    #expect(try store.clipIDs(in: home.id) == [id])
    #expect(try store.tags(of: id) == [.code])
    #expect(try store.search(.parse("invoice"), limit: 10).clips.map(\.id) == [id])
    #expect(
      try store.representations(clipID: id).map { try store.data(of: $0) }
        == representationsBefore)
    #expect(blobs.hashes.count == 1)
  }

  /// The image file stays for the undo window and goes when it ends.
  @Test func theBlobStaysUntilThePurge() throws {
    let store = try StoreFixtures.inMemoryStore(clock: clock, blobs: blobs)
    let id = try store.insert(StoreFixtures.image(bytes: 50_000)).clip.id

    let deleted = try store.deleteForUndo(id: id)
    #expect(blobs.hashes.count == 1)

    try store.purge(deleted)
    #expect(blobs.hashes.isEmpty)
  }

  @Test func thePurgeKeepsABlobAnotherClipStillUses() throws {
    let store = try StoreFixtures.inMemoryStore(clock: clock, blobs: blobs)
    let image = StoreFixtures.image(bytes: 50_000).items[0][0]
    let id = try store.insert(NewClip(items: [[image]], kind: .image, text: nil, sourceApp: nil))
      .clip.id
    let kept = try store.insert(
      NewClip(
        items: [[image, .init(type: Self.plainText, data: Data("n".utf8))]], kind: .image,
        text: "n", sourceApp: nil)
    ).clip.id

    try store.purge(try store.deleteForUndo(id: id))

    #expect(try store.data(of: try store.representations(clipID: kept)[0]) == image.data)
  }

  /// A retention sweep or Clear history inside the undo window must not
  /// take the deleted clip's image: Undo would bring back a broken card.
  @Test func sweepAndClearKeepTheBlobOfAPendingDelete() throws {
    let store = try StoreFixtures.inMemoryStore(clock: clock, blobs: blobs)
    let id = try store.insert(StoreFixtures.image(bytes: 50_000)).clip.id
    let deleted = try store.deleteForUndo(id: id)

    try store.sweep(retention: .forever)
    try store.clearHistory()
    #expect(blobs.hashes.count == 1)

    #expect(try store.restore(deleted) == id)
    #expect(try store.data(of: try store.representations(clipID: id)[0]).count == 50_000)
  }

  /// The user copied the same thing again inside the undo window: that
  /// copy is the clip now. Undo gives it back what the user had marked.
  @Test func restoringContentCopiedAgainMergesIntoTheNewCopy() throws {
    let store = try StoreFixtures.inMemoryStore(clock: clock, blobs: blobs)
    let id = try store.insert(StoreFixtures.text("same words")).clip.id
    try store.setPinned(true, clipID: id)
    let category = try store.createCategory(name: "Work")
    try store.add(clipID: id, to: category.id)
    let deleted = try store.deleteForUndo(id: id)
    clock.advance(seconds: 5)
    let again = try store.insert(StoreFixtures.text("same words")).clip.id

    let restored = try store.restore(deleted)

    #expect(restored == again)
    #expect(try store.clipCount() == 1)
    #expect(try store.clip(id: again)?.isPinned == true)
    #expect(try store.clipIDs(in: category.id) == [again])
  }

  /// A category deleted inside the undo window stays deleted; the clip
  /// comes back without it.
  @Test func restoringSkipsACategoryDeletedInTheWindow() throws {
    let store = try StoreFixtures.inMemoryStore(clock: clock, blobs: blobs)
    let id = try store.insert(StoreFixtures.text("words")).clip.id
    let gone = try store.createCategory(name: "Gone")
    let kept = try store.createCategory(name: "Kept")
    try store.add(clipID: id, to: gone.id)
    try store.add(clipID: id, to: kept.id)
    let deleted = try store.deleteForUndo(id: id)
    try store.deleteCategory(id: gone.id)

    #expect(try store.restore(deleted) == id)

    #expect(try store.categories().map(\.name) == ["Kept"])
    #expect(try store.clipIDs(in: kept.id) == [id])
  }

  /// A table a later migration adds, pointing at `clips` with ON DELETE
  /// CASCADE (the rule in `StoreSchema`), is deleted and put back with the
  /// clip, with no change to the delete code (review round 1, finding 3).
  @Test func aLaterTableThatPointsAtClipsIsPutBackByUndo() throws {
    let store = try StoreFixtures.inMemoryStore(clock: clock, blobs: blobs)
    let id = try store.insert(StoreFixtures.text("words")).clip.id
    try store.database.write { db in
      try db.execute(
        sql: """
          CREATE TABLE probe (
            clip_id INTEGER NOT NULL REFERENCES clips(id) ON DELETE CASCADE, note TEXT)
          """)
      try db.execute(sql: "INSERT INTO probe VALUES (?, 'kept note')", arguments: [id])
    }
    let notes = {
      try store.database.read { try String.fetchAll($0, sql: "SELECT note FROM probe") }
    }

    let deleted = try store.deleteForUndo(id: id)
    #expect(try notes().isEmpty)

    #expect(try store.restore(deleted) == id)
    #expect(try notes() == ["kept note"])
  }

  /// A delete whose commit fails keeps the clip, and must not keep holding
  /// its image file: a hold left behind would stop every later sweep or
  /// delete from removing it (review round 1, finding 4).
  @Test func aDeleteWhoseCommitFailsHoldsNoFile() throws {
    let store = try StoreFixtures.inMemoryStore(clock: clock, blobs: blobs)
    let id = try store.insert(StoreFixtures.image(bytes: 50_000)).clip.id
    // A key checked only at commit: deleting the clip fails there.
    try store.database.write { db in
      try db.execute(
        sql: """
          CREATE TABLE blocker (
            clip_id INTEGER NOT NULL REFERENCES clips(id) DEFERRABLE INITIALLY DEFERRED)
          """)
      try db.execute(sql: "INSERT INTO blocker VALUES (?)", arguments: [id])
    }

    #expect(throws: (any Error).self) { try store.deleteForUndo(id: id) }

    #expect(try store.clip(id: id) != nil)
    #expect(store.heldHashes().isEmpty)
    try store.database.write { try $0.execute(sql: "DELETE FROM blocker") }
    try store.deleteClip(id: id)
    #expect(blobs.hashes.isEmpty)
  }

  @Test func deletingAClipThatIsNotStoredThrows() throws {
    let store = try StoreFixtures.inMemoryStore(clock: clock, blobs: blobs)
    #expect(throws: ClipStoreError.clipNotFound(42)) { try store.deleteForUndo(id: 42) }
  }

  /// File clips are links to the user's files (lead decision): deleting
  /// one removes Tote's rows and blobs, never the file it names.
  @Test func deletingAFileClipLeavesTheUsersFile() throws {
    try StoreFixtures.withTemporaryFolder { folder in
      let userFile = folder.appendingPathComponent("Report.pdf")
      try Data("the user's own file".utf8).write(to: userFile)
      let store = try ClipStore(dataDir: folder.appendingPathComponent("data"))
      let id = try store.insert(
        NewClip(
          items: [[.init(type: ClipStore.fileURLType, data: Data(userFile.absoluteString.utf8))]],
          kind: .file, text: nil, sourceApp: "com.apple.finder")
      ).clip.id

      try store.purge(try store.deleteForUndo(id: id))

      #expect(try store.clip(id: id) == nil)
      #expect(FileManager.default.fileExists(atPath: userFile.path))
      #expect(try Data(contentsOf: userFile) == Data("the user's own file".utf8))
    }
  }
}

/// SQLite `secure_delete` (user decision 4, audit item 13): deleted,
/// cleared and expired clips are overwritten in the database file, not
/// only unlinked from it, so a copy of the file does not give them back.
/// That includes the full-text index (review round 1, finding 1): FTS5
/// keeps the 3-letter pieces of the text in its segments, so every piece
/// is checked, not only the whole text, in both ways the store cleans the
/// index (FTS5 `secure-delete` from SQLite 3.44, `optimize` before).
@Suite struct ClipStoreSecureDeleteTests {
  /// Lower case, and none of its 3-letter pieces occurs in SQLite's own
  /// bytes (the trigram index folds case).
  static let secret = "qzxjvwkpfy"

  static var trigrams: [String] {
    let letters = Array(secret)
    return (0...(letters.count - 3)).map { String(letters[$0..<($0 + 3)]) }
  }

  /// The bytes of the database and its WAL, where SQLite keeps page images.
  static func fileBytes(in dataDir: URL) throws -> Data {
    var bytes = Data()
    for suffix in ["", "-wal"] {
      let url = dataDir.appendingPathComponent(ClipStore.databaseFileName + suffix)
      if FileManager.default.fileExists(atPath: url.path) { bytes += try Data(contentsOf: url) }
    }
    return bytes
  }

  /// The whole secret and each of its 3-letter pieces still in the bytes.
  static func leftovers(in dataDir: URL) throws -> [String] {
    let bytes = try fileBytes(in: dataDir)
    return ([secret] + trigrams).filter { bytes.range(of: Data($0.utf8)) != nil }
  }

  static func store(
    in folder: URL, cleanup: ClipStore.IndexCleanup?,
    now: @escaping @Sendable () -> Date = Date.init
  ) throws -> ClipStore {
    let pool = try DatabasePool(
      path: folder.appendingPathComponent(ClipStore.databaseFileName).path,
      configuration: ClipStore.configuration)
    return try ClipStore(
      database: pool,
      blobs: DiskBlobStore(folder: folder.appendingPathComponent("blobs", isDirectory: true)),
      now: now, indexCleanup: cleanup)
  }

  @Test func theStoreTurnsOnSecureDelete() throws {
    try StoreFixtures.withTemporaryFolder { folder in
      let store = try ClipStore(dataDir: folder)
      let writer = try store.database.write { db in
        try Int.fetchOne(db, sql: "PRAGMA secure_delete")
      }
      #expect(writer == 1)
    }
    let memory = try StoreFixtures.inMemoryStore()
    #expect(try memory.database.read { try Int.fetchOne($0, sql: "PRAGMA secure_delete") } == 1)
  }

  @Test(arguments: [
    ("3.43.2", false), ("3.44.0", true), ("3.54.0", true), ("4.0.0", true),
    ("3.9.1", false), ("junk", false),
  ])
  func theIndexCleanupFollowsTheSQLiteVersion(version: String, secureDelete: Bool) {
    #expect(
      ClipStore.IndexCleanup(sqliteVersion: version) == (secureDelete ? .secureDelete : .optimize))
  }

  enum Removal: String, CaseIterable, Sendable {
    case deleteWithUndo, clearHistory, sweep
  }

  /// The deleted text, and every 3-letter piece of it, is in neither the
  /// database file nor its WAL.
  @Test(arguments: Removal.allCases, [ClipStore.IndexCleanup.secureDelete, .optimize, nil])
  func removedTextIsNotInTheFileBytes(removal: Removal, cleanup: ClipStore.IndexCleanup?) throws {
    try StoreFixtures.withTemporaryFolder { folder in
      let clock = ManualClock()
      let store = try Self.store(in: folder, cleanup: cleanup, now: { clock.now })
      try store.insert(StoreFixtures.text("a clip that stays"))
      let id = try store.insert(StoreFixtures.text(Self.secret)).clip.id
      // Make SQLite copy the pages into the main file, as it does by itself
      // over time, so the text is in both files before the delete.
      try store.database.writeWithoutTransaction { _ = try $0.checkpoint(.passive) }
      #expect(try Self.leftovers(in: folder) == [Self.secret] + Self.trigrams)

      switch removal {
      case .deleteWithUndo:
        try store.purge(try store.deleteForUndo(id: id))
      case .clearHistory:
        try store.setPinned(true, clipID: 1)
        try store.clearHistory()
      case .sweep:
        try store.setPinned(true, clipID: 1)
        clock.advance(days: 40)
        try store.sweep(retention: .days30)
      }

      #expect(try store.clip(id: id) == nil)
      #expect(try Self.leftovers(in: folder) == [])
      // Search still works on what is left.
      #expect(try store.search(.parse("stays"), limit: 5).clips.map(\.id) == [1])
    }
  }

  /// The helper exits right after a delete's commit, before its
  /// `optimize` (review round 2, finding 1; `StdioHost` exits without
  /// waiting for the worker). The marker committed with the delete makes
  /// the after-hello job of the next launch optimize the index. Adapted
  /// from the reviewer's kill-window probe: it commits through the store's
  /// own commit step (`commitDelete`), which writes the marker, and stops
  /// there, as an exit at that moment would.
  @Test(arguments: [
    (ClipStore.IndexCleanup.secureDelete, true), (.secureDelete, false), (.optimize, true),
    (.optimize, false),
  ])
  func aDeleteCutOffBeforeItsOptimizeIsCleanedAtTheNextLaunch(
    cleanup: ClipStore.IndexCleanup, bulk: Bool
  ) throws {
    try StoreFixtures.withTemporaryFolder { folder in
      do {
        let store = try Self.store(in: folder, cleanup: cleanup)
        store.wipeFreedPagesIfNeeded()
        let keep = try store.insert(StoreFixtures.text("a clip that stays")).clip.id
        try store.setPinned(true, clipID: keep)
        try store.insert(StoreFixtures.text(Self.secret))
        // What Clear history (bulk) or a single delete commits, and no more.
        let needsOptimize = try store.database.writeWithoutTransaction { db in
          try store.commitDelete(db, bulk: bulk) { db in
            try db.execute(sql: "DELETE FROM clips WHERE is_pinned = 0 AND is_favourite = 0")
            return ((), [])
          }.needsOptimize
        }
        // A single delete in secure-delete mode needs no optimize at all.
        #expect(needsOptimize == (bulk || cleanup == .optimize))
        store.truncateLog()
        #expect(
          try store.setting(Bool.self, forKey: ClipStore.indexNeedsOptimizeKey)
            == (needsOptimize ? true : nil))
      }
      // The next launch: open, then the after-hello job.
      let store = try Self.store(in: folder, cleanup: cleanup)
      store.wipeFreedPagesIfNeeded()

      #expect(try Self.leftovers(in: folder) == [])
      #expect(try store.setting(Bool.self, forKey: ClipStore.indexNeedsOptimizeKey) == nil)
    }
  }

  /// A delete that runs to the end leaves no marker behind.
  @Test(arguments: [ClipStore.IndexCleanup.secureDelete, .optimize])
  func aFinishedDeleteLeavesNoMarker(cleanup: ClipStore.IndexCleanup) throws {
    try StoreFixtures.withTemporaryFolder { folder in
      let store = try Self.store(in: folder, cleanup: cleanup)
      try store.insert(StoreFixtures.text(Self.secret))
      try store.clearHistory()
      #expect(try store.setting(Bool.self, forKey: ClipStore.indexNeedsOptimizeKey) == nil)
      #expect(try Self.leftovers(in: folder) == [])
    }
  }

  /// A sweep or Clear history pauses FTS5 secure-delete for its rows; it
  /// must be on again after, or every later single delete keeps its text
  /// in the index (review round 2, finding 2).
  @Test(arguments: [Removal.clearHistory, .sweep])
  func aSingleDeleteAfterABulkDeleteLeavesNoText(bulk: Removal) throws {
    try StoreFixtures.withTemporaryFolder { folder in
      let clock = ManualClock()
      let store = try Self.store(in: folder, cleanup: .secureDelete, now: { clock.now })
      let old = try store.insert(StoreFixtures.text("an old clip")).clip.id
      clock.advance(days: 40)
      let secret = try store.insert(StoreFixtures.text(Self.secret)).clip.id
      try store.setPinned(true, clipID: secret)
      if bulk == .clearHistory {
        #expect(try store.clearHistory() == 1)
      } else {
        #expect(try store.sweep(retention: .days30) == 1)
      }
      #expect(try store.clip(id: old) == nil)
      let option = try store.database.read { db in
        try Int.fetchOne(db, sql: "SELECT v FROM clips_fts_config WHERE k = 'secure-delete'")
      }
      #expect(option == 1)

      try store.purge(try store.deleteForUndo(id: secret))

      #expect(try Self.leftovers(in: folder) == [])
    }
  }

  /// A history written before this version, with secure_delete off, still
  /// holds deleted text in its free pages and in old index segments. The
  /// wipe clears both, once.
  @Test func anExistingDatabaseIsWipedOnce() throws {
    try StoreFixtures.withTemporaryFolder { folder in
      do {
        let store = try ClipStore(dataDir: folder)
        try store.insert(StoreFixtures.text("a clip that stays"))
        try store.insert(StoreFixtures.text(Self.secret))
      }
      try Self.olderToteDeletes(Self.secret, in: folder)
      #expect(!(try Self.leftovers(in: folder)).isEmpty)

      let store = try ClipStore(dataDir: folder)
      // Opening does not wipe: that waits until after hello.
      #expect(try store.setting(Bool.self, forKey: ClipStore.freedPagesWipedKey) == nil)

      #expect(store.wipeFreedPagesIfNeeded())

      #expect(try Self.leftovers(in: folder) == [])
      #expect(try store.clipCount() == 1)
      #expect(try store.setting(Bool.self, forKey: ClipStore.freedPagesWipedKey) == true)
      #expect(!store.wipeFreedPagesIfNeeded())
    }
  }

  /// A wipe that fails (or is killed: SQLite rolls a VACUUM back as one
  /// transaction) leaves a good history, an empty WAL and no flag, so the
  /// next launch tries again.
  @Test func aFailedWipeLeavesAGoodHistoryAndTriesAgainLater() throws {
    struct Killed: Error {}
    try StoreFixtures.withTemporaryFolder { folder in
      do {
        let store = try ClipStore(dataDir: folder)
        try store.insert(StoreFixtures.text("a clip that stays"))
        try store.insert(StoreFixtures.text(Self.secret))
      }
      try Self.olderToteDeletes(Self.secret, in: folder)
      let store = try ClipStore(dataDir: folder)

      #expect(!store.wipeFreedPagesIfNeeded(vacuum: { _ in throw Killed() }))

      #expect(try store.setting(Bool.self, forKey: ClipStore.freedPagesWipedKey) == nil)
      #expect(try store.recentClips(limit: 5).map(\.text) == ["a clip that stays"])
      let wal = folder.appendingPathComponent(ClipStore.databaseFileName + "-wal")
      #expect(try FileManager.default.attributesOfItem(atPath: wal.path)[.size] as? Int == 0)

      #expect(store.wipeFreedPagesIfNeeded())
      #expect(try Self.leftovers(in: folder) == [])
    }
  }

  /// An older Tote deletes `text`: no secure_delete, no index clean-up,
  /// and the wipe flag not yet set.
  static func olderToteDeletes(_ text: String, in folder: URL) throws {
    var config = Configuration()
    config.prepareDatabase { db in try db.execute(sql: "PRAGMA secure_delete = OFF") }
    let pool = try DatabasePool(
      path: folder.appendingPathComponent(ClipStore.databaseFileName).path,
      configuration: config)
    try pool.write { db in
      try db.execute(
        sql: "INSERT INTO clips_fts(clips_fts, rank) VALUES('secure-delete', 0)")
      try db.execute(sql: "DELETE FROM clips WHERE text = ?", arguments: [text])
      try db.execute(
        sql: "DELETE FROM settings WHERE key = ?", arguments: [ClipStore.freedPagesWipedKey])
    }
    try pool.writeWithoutTransaction { _ = try $0.checkpoint(.truncate) }
  }
}
