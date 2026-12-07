import Foundation
import GRDB
import Testing

@testable import ToteCore

/// S18: a damaged database file must not leave the helper with no store
/// (no capture, no shelf) on every launch from then on. The helper moves
/// the damaged file aside and starts an empty history; anything that is
/// not damage (a folder it cannot write, a full disk) is left alone and
/// reported, so a passing problem never costs the user their history.
@Suite struct ClipStoreRecoveryTests {
  private static func database(in folder: URL) -> URL {
    folder.appendingPathComponent(ClipStore.databaseFileName)
  }

  private static func damagedCopy(in folder: URL) -> URL {
    folder.appendingPathComponent("damaged", isDirectory: true)
      .appendingPathComponent(ClipStore.databaseFileName)
  }

  @Test func aHealthyStoreOpensWithItsClips() throws {
    try StoreFixtures.withTemporaryFolder { folder in
      do {
        let store = try ClipStore(dataDir: folder)
        try store.insert(StoreFixtures.text("kept"))
      }

      let opened = try ClipStore.openRecoveringDamage(dataDir: folder)

      #expect(opened.recoveredFromDamage == false)
      #expect(opened.errorEvent == nil)
      #expect(try opened.store.clipCount() == 1)
      #expect(!FileManager.default.fileExists(atPath: Self.damagedCopy(in: folder).path))
    }
  }

  @Test func aFileThatIsNotADatabaseIsMovedAsideAndAnEmptyStoreOpens() throws {
    try StoreFixtures.withTemporaryFolder { folder in
      let garbage = Data((0..<8_192).map { UInt8(truncatingIfNeeded: $0 &* 31 &+ 7) })
      try garbage.write(to: Self.database(in: folder))

      let opened = try ClipStore.openRecoveringDamage(dataDir: folder)

      #expect(opened.recoveredFromDamage == true)
      #expect(opened.errorEvent?.code == .internal)
      #expect(opened.errorEvent?.replyTo == nil)
      #expect(try opened.store.clipCount() == 0)
      try opened.store.insert(StoreFixtures.text("works again"))
      #expect(try opened.store.clipCount() == 1)
      #expect(try Data(contentsOf: Self.damagedCopy(in: folder)) == garbage)
    }
  }

  /// A store whose schema pages are overwritten: the file header is fine,
  /// so it opens, and the damage shows when the schema is read.
  @Test func aStoreWithADamagedSchemaIsMovedAsideWithItsJournalFiles() throws {
    try StoreFixtures.withTemporaryFolder { folder in
      do {
        let store = try ClipStore(dataDir: folder)
        try store.insert(StoreFixtures.text("lost"))
      }
      let url = Self.database(in: folder)
      var bytes = try Data(contentsOf: url)
      #expect(bytes.count > 4_096)
      bytes.replaceSubrange(100..<4_096, with: Data(repeating: 0xA5, count: 3_996))
      try bytes.write(to: url)
      let wal = folder.appendingPathComponent(ClipStore.databaseFileName + "-wal")
      try Data("stale journal".utf8).write(to: wal)

      let opened = try ClipStore.openRecoveringDamage(dataDir: folder)

      #expect(opened.recoveredFromDamage == true)
      #expect(try opened.store.clipCount() == 0)
      let aside = folder.appendingPathComponent("damaged", isDirectory: true)
      #expect(
        FileManager.default.fileExists(
          atPath: aside.appendingPathComponent(ClipStore.databaseFileName + "-wal").path))
    }
  }

  /// Only the last damaged copy is kept: it holds clipboard history, and a
  /// pile of old copies would keep it past the user's retention for good.
  @Test func aSecondDamageReplacesTheFirstCopy() throws {
    try StoreFixtures.withTemporaryFolder { folder in
      try Data(repeating: 1, count: 4_096).write(to: Self.database(in: folder))
      _ = try ClipStore.openRecoveringDamage(dataDir: folder)
      try Data(repeating: 2, count: 4_096).write(to: Self.database(in: folder))
      for suffix in ["-wal", "-shm"] {
        try? FileManager.default.removeItem(
          at: folder.appendingPathComponent(ClipStore.databaseFileName + suffix))
      }

      let opened = try ClipStore.openRecoveringDamage(dataDir: folder)

      #expect(opened.recoveredFromDamage == true)
      #expect(
        try Data(contentsOf: Self.damagedCopy(in: folder)) == Data(repeating: 2, count: 4_096))
    }
  }

  /// Not damage: SQLite cannot open the path at all. Moving anything here
  /// could throw away a healthy history over a passing problem.
  @Test func aStoreThatCannotOpenForAnotherReasonThrowsAndMovesNothing() throws {
    try StoreFixtures.withTemporaryFolder { folder in
      try FileManager.default.createDirectory(
        at: Self.database(in: folder), withIntermediateDirectories: true)

      #expect(throws: (any Error).self) {
        try ClipStore.openRecoveringDamage(dataDir: folder)
      }

      var isFolder: ObjCBool = false
      #expect(
        FileManager.default.fileExists(
          atPath: Self.database(in: folder).path, isDirectory: &isFolder)
          && isFolder.boolValue)
      #expect(
        !FileManager.default.fileExists(
          atPath: folder.appendingPathComponent("damaged", isDirectory: true).path))
    }
  }

  @Test(arguments: [
    (ResultCode.SQLITE_CORRUPT, true), (.SQLITE_NOTADB, true), (.SQLITE_CANTOPEN, false),
    (.SQLITE_FULL, false), (.SQLITE_BUSY, false), (.SQLITE_IOERR, false),
  ])
  func onlyCorruptAndNotADatabaseCountAsDamage(code: ResultCode, isDamage: Bool) {
    #expect(ClipStore.isDamage(DatabaseError(resultCode: code)) == isDamage)
  }
}
