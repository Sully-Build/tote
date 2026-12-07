import Foundation
import os

@testable import ToteCore

/// A clock a test moves by hand, so retention tests never read the real time.
final class ManualClock: Sendable {
  private let current: OSAllocatedUnfairLock<Date>

  init(_ start: Date = Date(timeIntervalSince1970: 1_800_000_000)) {
    current = OSAllocatedUnfairLock(initialState: start)
  }

  var now: Date { current.withLock { $0 } }

  func advance(days: Double) {
    current.withLock { $0 = $0.addingTimeInterval(days * 86_400) }
  }

  func advance(seconds: Double) {
    current.withLock { $0 = $0.addingTimeInterval(seconds) }
  }
}

/// A blob store in memory, so store tests do not write to disk.
final class FakeBlobStore: BlobStore {
  private let blobs = OSAllocatedUnfairLock<[String: Data]>(initialState: [:])

  var hashes: Set<String> { blobs.withLock { Set($0.keys) } }

  func write(_ data: Data, hash: String) throws {
    blobs.withLock { $0[hash] = data }
  }

  func read(hash: String) throws -> Data {
    guard let data = blobs.withLock({ $0[hash] }) else { throw BlobStoreError.missing(hash: hash) }
    return data
  }

  func remove(hash: String) throws {
    _ = blobs.withLock { $0.removeValue(forKey: hash) }
  }

  func allHashes() throws -> Set<String> { hashes }

  func url(for hash: String) -> URL {
    URL(fileURLWithPath: "/fake-blobs").appendingPathComponent(hash)
  }
}

enum StoreFixtures {
  /// A fresh folder under the system temp folder. The caller must delete
  /// it (`defer`, or a suite's `deinit`); prefer `withTemporaryFolder`,
  /// which cannot forget. A folder left behind stays on disk for good.
  static func temporaryFolder() throws -> URL {
    let url = FileManager.default.temporaryDirectory
      .appendingPathComponent("tote-store-tests-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
  }

  /// Runs `body` with a fresh temp folder and deletes the folder after it,
  /// also when `body` throws.
  static func withTemporaryFolder<T, Failure: Error>(
    _ body: (URL) throws(Failure) -> T
  ) throws -> T {
    let folder = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    return try body(folder)
  }

  /// `withTemporaryFolder` for an async body.
  static func withTemporaryFolder<T, Failure: Error>(
    isolation: isolated (any Actor)? = #isolation,
    _ body: (URL) async throws(Failure) -> T
  ) async throws -> T {
    let folder = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    return try await body(folder)
  }

  static func inMemoryStore(
    clock: ManualClock = ManualClock(), blobs: FakeBlobStore = FakeBlobStore()
  ) throws -> ClipStore {
    try ClipStore.inMemory(blobs: blobs, now: { clock.now })
  }

  static func text(_ string: String, app: String? = "com.example.editor") -> NewClip {
    NewClip(
      items: [[.init(type: PasteboardType("public.utf8-plain-text"), data: Data(string.utf8))]],
      kind: .text,
      text: string,
      sourceApp: app
    )
  }

  static func image(bytes: Int, seed: UInt8 = 7) -> NewClip {
    NewClip(
      items: [
        [
          .init(
            type: PasteboardType("public.png"),
            data: Data((0..<bytes).map { UInt8(truncatingIfNeeded: $0) &+ seed }))
        ]
      ],
      kind: .image,
      text: nil,
      sourceApp: "com.apple.screencaptureui"
    )
  }
}
