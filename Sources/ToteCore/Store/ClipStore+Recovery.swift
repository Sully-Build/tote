import Foundation
import GRDB

/// A store the helper opened at launch, and whether it had to start over.
public struct OpenedStore: Sendable {
  public let store: ClipStore
  /// The database was damaged: it was moved to `dataDir/damaged/` and this
  /// store is empty. The helper tells the host once (`event.error`).
  public let recoveredFromDamage: Bool

  /// What the helper sends the host after a recovery, once: the host may
  /// show it or log it. Fixed text, never a path or content.
  public var errorEvent: ToteProtocol.ErrorEventMessage? {
    guard recoveredFromDamage else { return nil }
    return ToteProtocol.ErrorEventMessage(
      code: .internal,
      message: "the clip history file was damaged; Tote moved it aside and started a new history")
  }
}

extension ClipStore {
  /// Opens the store in `dataDir` as `init(dataDir:now:)` does. If SQLite
  /// says the database file is damaged (`isDamage`), the file and its
  /// journal files move to `dataDir/damaged/` (replacing the copy kept from
  /// any earlier damage) and an empty store opens in their place.
  ///
  /// Without this, one damaged file left the helper with no store on every
  /// launch from then on: no capture, no shelf, until someone deleted the
  /// file by hand. Any other error (a folder it cannot write, a full disk,
  /// a lock) throws and moves nothing, so a problem that passes never costs
  /// the user their history. Only the last damaged copy is kept: it holds
  /// clipboard history, and old copies would keep it past the user's
  /// retention for good. Blobs only the damaged copy used go at the next
  /// sweep, as orphans.
  ///
  /// Damage found only later, in a page no launch reads, is not caught
  /// here; reads and writes then fail with an error.
  public static func openRecoveringDamage(
    dataDir: URL, now: @escaping @Sendable () -> Date = Date.init
  ) throws -> OpenedStore {
    do {
      return OpenedStore(
        store: try ClipStore(dataDir: dataDir, now: now), recoveredFromDamage: false)
    } catch let error as DatabaseError where isDamage(error) {
      try moveDamagedDatabaseAside(in: dataDir)
      return OpenedStore(
        store: try ClipStore(dataDir: dataDir, now: now), recoveredFromDamage: true)
    }
  }

  /// `SQLITE_CORRUPT` (a page or the schema is broken) and `SQLITE_NOTADB`
  /// (the file is not a database). Every other code can pass or is not
  /// about the file's content.
  static func isDamage(_ error: DatabaseError) -> Bool {
    error.resultCode == .SQLITE_CORRUPT || error.resultCode == .SQLITE_NOTADB
  }

  static let damagedFolderName = "damaged"

  /// Removes the damaged database copy kept in `dataDir/damaged/` (Clear
  /// history): it holds clipboard history the user asked to clear. No
  /// folder is not an error.
  public static func removeDamagedCopy(in dataDir: URL) throws {
    let aside = dataDir.appendingPathComponent(damagedFolderName, isDirectory: true)
    do {
      try FileManager.default.removeItem(at: aside)
    } catch CocoaError.fileNoSuchFile {
      return
    }
  }

  private static func moveDamagedDatabaseAside(in dataDir: URL) throws {
    let files = FileManager.default
    let aside = dataDir.appendingPathComponent(damagedFolderName, isDirectory: true)
    if files.fileExists(atPath: aside.path) { try files.removeItem(at: aside) }
    try files.createDirectory(at: aside, withIntermediateDirectories: true)
    for suffix in ["", "-wal", "-shm"] {
      let name = databaseFileName + suffix
      let file = dataDir.appendingPathComponent(name)
      guard files.fileExists(atPath: file.path) else { continue }
      try files.moveItem(at: file, to: aside.appendingPathComponent(name))
    }
  }
}
