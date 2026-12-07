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
@Suite struct ClipStoreSecureDeleteTests {
  static let secret = "R6-SECRET-7f3a9c-do-not-keep"

  /// The bytes of the database and its WAL, where SQLite keeps page images.
  static func fileBytes(in dataDir: URL) throws -> Data {
    var bytes = Data()
    for suffix in ["", "-wal"] {
      let url = dataDir.appendingPathComponent(ClipStore.databaseFileName + suffix)
      if FileManager.default.fileExists(atPath: url.path) { bytes += try Data(contentsOf: url) }
    }
    return bytes
  }

  static func contains(_ bytes: Data, _ text: String) -> Bool {
    bytes.range(of: Data(text.utf8)) != nil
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

  enum Removal: String, CaseIterable, Sendable {
    case deleteWithUndo, clearHistory, sweep
  }

  /// The deleted text is in neither the database file nor its WAL.
  @Test(arguments: Removal.allCases)
  func removedTextIsNotInTheFileBytes(removal: Removal) throws {
    try StoreFixtures.withTemporaryFolder { folder in
      let clock = ManualClock()
      let store = try ClipStore(dataDir: folder, now: { clock.now })
      try store.insert(StoreFixtures.text("a clip that stays"))
      let id = try store.insert(StoreFixtures.text(Self.secret)).clip.id
      // Make SQLite copy the pages into the main file, as it does by itself
      // over time, so the text is in both files before the delete.
      try store.database.writeWithoutTransaction { _ = try $0.checkpoint(.passive) }
      #expect(Self.contains(try Self.fileBytes(in: folder), Self.secret))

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
      #expect(!Self.contains(try Self.fileBytes(in: folder), Self.secret))
    }
  }

  /// A history written before this version, with secure_delete off, still
  /// holds deleted text in its free pages. The first open wipes them once.
  @Test func anExistingDatabaseIsWipedOnceWhenOpened() throws {
    try StoreFixtures.withTemporaryFolder { folder in
      do {
        let store = try ClipStore(dataDir: folder)
        try store.insert(StoreFixtures.text("a clip that stays"))
        try store.insert(StoreFixtures.text(Self.secret))
      }
      // An older Tote: no secure_delete, and the flag not yet set.
      do {
        var config = Configuration()
        config.prepareDatabase { db in try db.execute(sql: "PRAGMA secure_delete = OFF") }
        let pool = try DatabasePool(
          path: folder.appendingPathComponent(ClipStore.databaseFileName).path,
          configuration: config)
        try pool.write { db in
          try db.execute(sql: "DELETE FROM clips WHERE text = ?", arguments: [Self.secret])
          try db.execute(
            sql: "DELETE FROM settings WHERE key = ?", arguments: [ClipStore.freedPagesWipedKey])
        }
        try pool.writeWithoutTransaction { _ = try $0.checkpoint(.truncate) }
      }
      #expect(Self.contains(try Self.fileBytes(in: folder), Self.secret))

      let store = try ClipStore(dataDir: folder)

      #expect(!Self.contains(try Self.fileBytes(in: folder), Self.secret))
      #expect(try store.clipCount() == 1)
      #expect(try store.setting(Bool.self, forKey: ClipStore.freedPagesWipedKey) == true)
    }
  }
}
