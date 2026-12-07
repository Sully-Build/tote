import Foundation

@testable import ToteCore

/// What a drag carries, in memory. Counts every read and every byte read,
/// so tests can prove what a drop did and did not read.
@MainActor final class FakeDrop: DropSource {
  /// One item: its types in order, each with data or `nil` (a read that
  /// fails for that type).
  typealias Item = [(PasteboardType, Data?)]

  var items: [Item]
  /// When true, `itemTypes()` returns `nil` (the drag source did not answer).
  var denyTypes = false

  private(set) var typeReads = 0
  private(set) var dataReads: [PasteboardType] = []
  private(set) var bytesRead = 0

  init(_ items: [Item]) { self.items = items }
  convenience init(item: Item) { self.init([item]) }

  func itemTypes() -> [[PasteboardType]]? {
    typeReads += 1
    if denyTypes { return nil }
    return items.map { $0.map(\.0) }
  }

  func data(forType type: PasteboardType, itemAt index: Int) -> Data? {
    dataReads.append(type)
    guard items.indices.contains(index) else { return nil }
    let data = items[index].first { $0.0 == type }?.1 ?? nil
    bytesRead += data?.count ?? 0
    return data
  }
}

/// Resolves file reference URLs (`file:///.file/id=…`) from a table, so no
/// test touches the file system.
final class FakeFileReferences: FileReferenceResolver, @unchecked Sendable {
  // Only touched from the main actor in tests.
  var paths: [String: URL] = [:]
  private(set) var asked: [String] = []

  func filePathURL(forReference text: String) -> URL? {
    asked.append(text)
    return paths[text]
  }
}

extension PasteboardType {
  static let tiff = PasteboardType("public.tiff")
  static let jpeg = PasteboardType("public.jpeg")
  static let url = PasteboardType("public.url")
  static let webArchive = PasteboardType("com.apple.webarchive")
  static let promisedFileURL = PasteboardType("com.apple.pasteboard.promised-file-url")
}
