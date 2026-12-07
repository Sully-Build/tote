import Foundation
import Testing

@testable import ToteCore

/// The one store test that writes real files, in a temp folder of its own.
@Suite struct DiskBlobStoreTests {
  let hash = String(repeating: "0f", count: 32)

  @Test func aBlobIsAFileNamedByItsHashAndReadsBack() throws {
    let folder = try StoreFixtures.temporaryFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let blobs = try DiskBlobStore(folder: folder.appendingPathComponent("blobs"))

    try blobs.write(Data("bytes".utf8), hash: hash)

    #expect(
      blobs.url(for: hash) == folder.appendingPathComponent("blobs").appendingPathComponent(hash))
    #expect(try Data(contentsOf: blobs.url(for: hash)) == Data("bytes".utf8))
    #expect(try blobs.read(hash: hash) == Data("bytes".utf8))
    #expect(try blobs.allHashes() == [hash])
  }

  @Test func removingTwiceAndReadingAMissingBlobAreHandled() throws {
    let folder = try StoreFixtures.temporaryFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let blobs = try DiskBlobStore(folder: folder)
    try blobs.write(Data("x".utf8), hash: hash)

    try blobs.remove(hash: hash)
    try blobs.remove(hash: hash)

    #expect(throws: BlobStoreError.missing(hash: hash)) { try blobs.read(hash: hash) }
    #expect(try blobs.allHashes().isEmpty)
  }

  /// The orphan sweep deletes every hash `allHashes` returns, so files that
  /// are not blobs must never be listed.
  @Test func filesThatAreNotBlobsAreNotListed() throws {
    let folder = try StoreFixtures.temporaryFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let blobs = try DiskBlobStore(folder: folder)
    for name in [
      ".DS_Store", "notes.txt", String(repeating: "A", count: 64),
      String(repeating: "a", count: 63),
    ] {
      FileManager.default.createFile(
        atPath: folder.appendingPathComponent(name).path, contents: Data())
    }
    try blobs.write(Data("x".utf8), hash: hash)

    #expect(try blobs.allHashes() == [hash])
  }

  @Test func aStoreOnDiskKeepsLargeDataAsABlobFile() throws {
    let folder = try StoreFixtures.temporaryFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let store = try ClipStore(dataDir: folder)
    let image = StoreFixtures.image(bytes: 100_000)

    let id = try store.insert(image).clip.id

    guard case .blob(_, let url) = try store.representations(clipID: id).first?.content else {
      Issue.record("expected a blob")
      return
    }
    #expect(
      url.deletingLastPathComponent().standardizedFileURL
        == folder.appendingPathComponent("blobs").standardizedFileURL)
    #expect(try Data(contentsOf: url) == image.representations[0].data)
  }
}
