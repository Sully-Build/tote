import Foundation
import Testing

@testable import ToteCore

/// The real maker's metadata read on temp files (never the user's), and
/// the rule that no file picture is written to disk. Quick Look itself
/// does not run in tests: its pictures are on the manual checklist.
@Suite(.timeLimit(.minutes(1))) struct QuickLookFilePicturesTests {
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

  /// The live maker reads metadata on the one shared queue, capped at 4.
  @Test func theLiveMakerUsesTheSharedQueueOfFour() {
    defer { cleanUp() }
    let live = QuickLookFilePictures()
    #expect(live.lookups === QuickLookFilePictures.sharedLookups)
    #expect(live.lookups.maxConcurrentOperationCount == 4)
    #expect(QuickLookFilePictures.makeLookupQueue().maxConcurrentOperationCount == 4)
  }

  /// A dead network disk: every read blocks. Only 4 reads hold a thread,
  /// each on the lookup queue (never on the caller's thread), and a read
  /// whose caller gave up before it started never runs. Every wait is on
  /// a count (enqueued, started, finished), never on the clock (ENV-4,
  /// ENV-5); the hang limit is the suite's.
  @Test func readsOnADeadDiskHoldAtMostFourThreadsAndCancelledOnesNeverRun() async {
    defer { cleanUp() }
    let disk = BlockingDisk()
    let queue = CountingQueue()
    let maker = QuickLookFilePictures(stamp: disk.stamp, queue: queue)

    let tasks = (0..<6).map { index in
      Task { await maker.lookup(URL(fileURLWithPath: "/Volumes/Gone/\(index)")) }
    }
    await disk.started.wait(until: 4)
    #expect(disk.offQueueCalls == 0)
    guard disk.offQueueCalls == 0 else {
      disk.release()
      return
    }
    await queue.enqueued.wait(until: 6)
    // All 6 are queued and 4 are stuck: the other 2 wait without a thread.
    #expect(disk.running == 4)

    // Every caller gives up: the 2 reads not started must never run.
    for task in tasks { task.cancel() }
    for task in tasks { _ = await task.value }
    disk.release()
    await queue.finished.wait(until: 6)
    #expect(disk.calls == 4)
    #expect(disk.peak <= 4)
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

/// A disk whose metadata reads block until released, and that counts them
/// and checks each runs on the lookup queue.
final class BlockingDisk: @unchecked Sendable {
  private let lock = NSLock()
  private let gate = DispatchSemaphore(value: 0)
  private var callCount = 0
  private var runningCount = 0
  private var offQueue = 0
  private var peakCount = 0
  private var released = false
  /// Counts reads that have started.
  let started = CountSignal()

  var calls: Int { lock.withLock { callCount } }
  var running: Int { lock.withLock { runningCount } }
  var offQueueCalls: Int { lock.withLock { offQueue } }
  /// The most reads that ran at once.
  var peak: Int { lock.withLock { peakCount } }

  var stamp: @Sendable (String) -> FileLookup {
    { [self] _ in
      let isOnQueue = OperationQueue.current?.name == QuickLookFilePictures.lookupQueueName
      let wait = lock.withLock { () -> Bool in
        callCount += 1
        runningCount += 1
        peakCount = max(peakCount, runningCount)
        if !isOnQueue { offQueue += 1 }
        return !released
      }
      started.add()
      if wait { gate.wait() }
      lock.withLock { runningCount -= 1 }
      return .missing
    }
  }

  func release() {
    let waiting = lock.withLock { () -> Int in
      released = true
      return runningCount
    }
    for _ in 0..<waiting { gate.signal() }
  }
}

/// The lookup queue, counting what is added and what finishes (a cancelled
/// operation finishes too, without running its block).
final class CountingQueue: OperationQueue, @unchecked Sendable {
  let enqueued = CountSignal()
  let finished = CountSignal()

  override init() {
    super.init()
    QuickLookFilePictures.configure(self)
  }

  override func addOperation(_ operation: Operation) {
    let finished = finished
    operation.completionBlock = { finished.add() }
    super.addOperation(operation)
    enqueued.add()
  }
}
