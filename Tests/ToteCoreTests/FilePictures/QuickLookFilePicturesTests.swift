import Foundation
import Testing

@testable import ToteCore

/// The real maker's metadata read on temp files (never the user's), and
/// the rule that no file picture is written to disk. Quick Look itself
/// does not run in tests: its pictures are on the manual checklist.
@Suite struct QuickLookFilePicturesTests {
  let folder: URL

  init() throws {
    folder = FileManager.default.temporaryDirectory
      .appendingPathComponent("tote-r8-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
  }

  private func cleanUp() {
    try? FileManager.default.removeItem(at: folder)
  }

  @Test func aFileGivesItsDateAndSize() async throws {
    defer { cleanUp() }
    let file = folder.appendingPathComponent("a.txt")
    try Data(repeating: 7, count: 1_234).write(to: file)
    let date = Date(timeIntervalSinceReferenceDate: 700_000_000)
    try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: file.path)

    let lookup = await QuickLookFilePictures().lookup(file)
    #expect(lookup == .found(FileStamp(modified: date, byteCount: 1_234, isFolder: false)))
  }

  @Test func aFolderIsAFolder() async throws {
    defer { cleanUp() }
    guard case .found(let stamp) = await QuickLookFilePictures().lookup(folder) else {
      Issue.record("no stamp")
      return
    }
    #expect(stamp.isFolder)
  }

  @Test func aMissingFileIsMissing() async {
    defer { cleanUp() }
    let gone = folder.appendingPathComponent("gone.pdf")
    #expect(await QuickLookFilePictures().lookup(gone) == .missing)
  }

  @Test func aLinkIsFollowed() async throws {
    defer { cleanUp() }
    let target = folder.appendingPathComponent("target", isDirectory: true)
    try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
    let link = folder.appendingPathComponent("link")
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: target)
    guard case .found(let stamp) = await QuickLookFilePictures().lookup(link) else {
      Issue.record("no stamp")
      return
    }
    #expect(stamp.isFolder)
  }

  @Test func aFileInAFolderWithNoAccessIsUnreadable() async throws {
    defer {
      try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
      cleanUp()
    }
    let locked = folder.appendingPathComponent("locked", isDirectory: true)
    try FileManager.default.createDirectory(at: locked, withIntermediateDirectories: true)
    let file = locked.appendingPathComponent("a.txt")
    try Data("x".utf8).write(to: file)
    try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: locked.path)
    defer {
      try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: locked.path)
    }
    #expect(await QuickLookFilePictures().lookup(file) == .unreadable)
  }

  @Test func atMostAFewMetadataReadsRunAtOnce() {
    defer { cleanUp() }
    #expect(QuickLookFilePictures.lookupWidth == 4)
  }

  /// Pictures stay in memory (lead decision). Quick Look can save a
  /// picture to a file (`saveBestRepresentation`); no file picture code
  /// may call that or any other file write.
  @Test func noFilePictureCodeWritesToDisk() throws {
    defer { cleanUp() }
    let sources = URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
      .deletingLastPathComponent().appendingPathComponent("Sources/ToteCore/FilePictures")
    let files = try FileManager.default.contentsOfDirectory(
      at: sources, includingPropertiesForKeys: nil
    ).filter { $0.pathExtension == "swift" }
    #expect(files.count == 3)
    let writes = [
      "saveBestRepresentation", ".write(", "write(to", "createFile", "CGImageDestination",
      "FileHandle(forWriting", "copyItem", "moveItem", "createDirectory", "cachesDirectory",
      "temporaryDirectory", "NSLog", "Logger(", "print(", "os_log",
    ]
    for file in files {
      let text = try String(contentsOf: file, encoding: .utf8)
      for word in writes {
        #expect(!text.contains(word), "\(file.lastPathComponent) uses \(word)")
      }
    }
  }
}
