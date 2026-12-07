import Foundation

/// The memory benchmark's folder (R14): `data/` is the helper's data folder
/// (the store), `files/` holds real files that file clips point to.
///
/// The tool deletes this folder (`clean`) and writes a history into it
/// (`seed`, `measure`), and a person may run it by hand with any path. Its
/// rules keep a wrong path from costing anyone their files: only a folder
/// the tool seeded itself carries the marker file, and only such a folder
/// is ever measured or removed.
public struct BenchFolder: Sendable {
  public let root: URL

  public init(root: URL) {
    self.root = root
  }

  public var data: URL { root.appendingPathComponent("data", isDirectory: true) }
  public var files: URL { root.appendingPathComponent("files", isDirectory: true) }
  public var marker: URL { root.appendingPathComponent(".tote-memory-benchmark") }

  /// Why the tool would not touch a folder. Nothing was written or removed.
  public enum Refusal: Error, Equatable, CustomStringConvertible {
    case notEmpty
    case noMarker

    public var description: String {
      switch self {
      case .notEmpty: "the folder exists and is not empty; seed needs a new or empty folder"
      case .noMarker: "not a benchmark folder (no marker file); nothing changed"
      }
    }
  }

  /// Before `seed` writes anything: the folder must be new or empty, or
  /// the marker would make someone's folder one that `clean` deletes
  /// whole (review round 1). Then makes the folder and its marker.
  public func prepareForSeed() throws {
    let fileManager = FileManager.default
    if fileManager.fileExists(atPath: root.path),
      try !fileManager.contentsOfDirectory(atPath: root.path).isEmpty
    {
      throw Refusal.notEmpty
    }
    try fileManager.createDirectory(at: files, withIntermediateDirectories: true)
    try Data().write(to: marker)
  }

  /// Before `measure` writes 1,000 copies into the store: only a folder
  /// `seed` made.
  public func requireMarker() throws {
    guard FileManager.default.fileExists(atPath: marker.path) else { throw Refusal.noMarker }
  }

  /// `clean`: only a folder `seed` made.
  public func remove() throws {
    try requireMarker()
    try FileManager.default.removeItem(at: root)
  }
}
