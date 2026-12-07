import Foundation

/// Large clip data on disk, one file per distinct content, named by the
/// SHA-256 of its bytes. Behind a protocol (AGENTS.md rule 2) so store tests
/// do not touch the file system.
public protocol BlobStore: Sendable {
  /// Stores `data` under `hash`. Writing a hash that exists is a no-op in
  /// effect, so two clips that share bytes share one file.
  func write(_ data: Data, hash: String) throws
  func read(hash: String) throws -> Data
  /// Removes the blob. Removing a missing blob is not an error.
  func remove(hash: String) throws
  /// Every hash on disk, for the orphan sweep.
  func allHashes() throws -> Set<String>
  /// The file path a host or a drag-out reads the blob from.
  func url(for hash: String) -> URL
}

public enum BlobStoreError: Error, Equatable {
  case missing(hash: String)
}

/// The production blob store: files under one folder (`dataDir/blobs/`).
public struct DiskBlobStore: BlobStore {
  public let folder: URL

  public init(folder: URL) throws {
    self.folder = folder
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
  }

  public func write(_ data: Data, hash: String) throws {
    let url = url(for: hash)
    if FileManager.default.fileExists(atPath: url.path) { return }
    // Atomic, so a crash mid-write never leaves a short file under a hash
    // that a later copy of the same bytes would trust.
    try data.write(to: url, options: .atomic)
  }

  public func read(hash: String) throws -> Data {
    do {
      return try Data(contentsOf: url(for: hash))
    } catch CocoaError.fileReadNoSuchFile {
      throw BlobStoreError.missing(hash: hash)
    }
  }

  public func remove(hash: String) throws {
    do {
      try FileManager.default.removeItem(at: url(for: hash))
    } catch CocoaError.fileNoSuchFile {
      return
    }
  }

  public func allHashes() throws -> Set<String> {
    let names = try FileManager.default.contentsOfDirectory(atPath: folder.path)
    return Set(names.filter(ContentHash.isValid))
  }

  public func url(for hash: String) -> URL {
    folder.appendingPathComponent(hash, isDirectory: false)
  }
}
