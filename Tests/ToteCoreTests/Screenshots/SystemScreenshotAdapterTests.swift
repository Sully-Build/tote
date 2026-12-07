import Foundation
import Testing

@testable import ToteCore

/// The real adapters, on a fresh temp folder only: never the Desktop or the
/// user's screenshot folder, and no screenshot is taken. The screen capture
/// mark is written by the test, the same way macOS writes it.
@MainActor @Suite(.serialized) struct SystemScreenshotAdapterTests {
  let folder: URL

  init() throws {
    folder = try StoreFixtures.temporaryFolder()
  }

  private func makeFile(_ name: String, marked: Bool) throws -> URL {
    let url = folder.appendingPathComponent(name)
    try Data([0x89, 0x50, 0x4E, 0x47]).write(to: url)
    if marked {
      let value = try PropertyListSerialization.data(
        fromPropertyList: true, format: .binary, options: 0)
      let result = value.withUnsafeBytes { bytes in
        setxattr(
          url.path, SystemScreenshotFileSystem.screenCaptureAttribute, bytes.baseAddress,
          bytes.count, 0, 0)
      }
      try #require(result == 0)
    }
    return url
  }

  @Test func readsTheScreenCaptureMarkAndTheFileKind() throws {
    defer { try? FileManager.default.removeItem(at: folder) }
    let fileSystem = SystemScreenshotFileSystem()
    let marked = try makeFile("bug.png", marked: true)
    let plain = try makeFile("Screenshot 2026-12-07 at 01.00.00.png", marked: false)
    let hidden = try makeFile(".Screenshot temp.png", marked: true)
    let subfolder = folder.appendingPathComponent("sub")
    try FileManager.default.createDirectory(at: subfolder, withIntermediateDirectories: false)

    let markedInfo = try #require(fileSystem.info(at: marked))
    #expect(markedInfo.isScreenCapture)
    #expect(markedInfo.isRegularFile)
    #expect(!markedInfo.isHidden)
    #expect(abs(markedInfo.createdAt.timeIntervalSinceNow) < 60)
    #expect(fileSystem.info(at: plain)?.isScreenCapture == false)
    #expect(fileSystem.info(at: hidden)?.isHidden == true)
    #expect(fileSystem.info(at: subfolder)?.isRegularFile == false)
    #expect(fileSystem.info(at: folder.appendingPathComponent("missing.png")) == nil)
    #expect(fileSystem.isDirectory(folder))
    #expect(!fileSystem.isDirectory(marked))
    #expect(Set(fileSystem.contents(of: folder)?.map(\.lastPathComponent) ?? []).count == 4)
  }

  @Test func aRenameKeepsTheFileIdentity() throws {
    defer { try? FileManager.default.removeItem(at: folder) }
    let fileSystem = SystemScreenshotFileSystem()
    let temp = try makeFile(".Screenshot temp.png", marked: true)
    let final = folder.appendingPathComponent("Screenshot.png")
    let before = try #require(fileSystem.info(at: temp))

    try FileManager.default.moveItem(at: temp, to: final)

    let after = try #require(fileSystem.info(at: final))
    #expect(after.identity == before.identity)
    #expect(after.isScreenCapture)
    #expect(!after.isHidden)
  }

  @Test func fseventsReportsAFileRenamedIntoTheFolderByItsFinalPath() async throws {
    defer { try? FileManager.default.removeItem(at: folder) }
    let source = FSEventsFolderEventSource()
    let target = folder.appendingPathComponent("Screenshot.png")
    let (stream, continuation) = AsyncStream<[FolderEvent]>.makeStream()
    let handle = try #require(source.watch(folder) { continuation.yield($0) })
    defer { handle.cancel() }

    let temp = try makeFile(".Screenshot temp.png", marked: true)
    try FileManager.default.moveItem(at: temp, to: target)

    let seen = await firstEvents(in: stream, matching: .changed(target), within: .seconds(10))
    #expect(seen, "no event for the final path within 10 s")
  }

  @Test func fseventsCannotWatchAMissingFolder() throws {
    defer { try? FileManager.default.removeItem(at: folder) }
    let missing = folder.appendingPathComponent("nope")
    #expect(FSEventsFolderEventSource().watch(missing) { _ in } == nil)
  }

  /// True when `wanted` arrives before the time limit. The limit only
  /// guards a broken FSEvents; a pass takes well under a second.
  private func firstEvents(
    in stream: AsyncStream<[FolderEvent]>, matching wanted: FolderEvent, within limit: Duration
  ) async -> Bool {
    await withTaskGroup(of: Bool.self) { group in
      group.addTask {
        for await events in stream where events.contains(wanted) { return true }
        return false
      }
      group.addTask {
        try? await Task.sleep(for: limit)
        return false
      }
      let first = await group.next() ?? false
      group.cancelAll()
      return first
    }
  }

  // MARK: SystemScreenshotFileReader (W2)

  @Test func theFileReaderGivesTheSizeAndTheBytes() throws {
    let url = folder.appendingPathComponent("Screenshot 1.png")
    let bytes = Data((0..<300).map { UInt8($0 % 256) })
    try bytes.write(to: url)
    let reader = SystemScreenshotFileReader()

    #expect(try reader.byteCount(of: url) == 300)
    #expect(try reader.contents(of: url) == bytes)
  }

  @Test func theFileReaderThrowsForAMissingFile() {
    let url = folder.appendingPathComponent("gone.png")
    let reader = SystemScreenshotFileReader()

    #expect(throws: (any Error).self) { try reader.byteCount(of: url) }
    #expect(throws: (any Error).self) { try reader.contents(of: url) }
  }
}
