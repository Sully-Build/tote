import Foundation

/// Splits the bytes read from stdin into protocol lines (one JSON message
/// per line, `protocol/tote.schema.json`).
///
/// Works on bytes, not text: a read can end in the middle of a multi-byte
/// UTF-8 character, and decoding each read on its own would corrupt it.
/// Lines are capped at `maxLineBytes`, so a host bug or a hostile peer that
/// never sends "\n" cannot grow the helper's memory without end.
public struct LineBuffer: Sendable {
  public enum Item: Equatable, Sendable {
    /// One complete line, without its "\n" (or "\r\n").
    case line(Data)
    /// A line went past `maxLineBytes` (counting a "\r" before its "\n");
    /// it is dropped up to its "\n".
    case tooLong
  }

  public let maxLineBytes: Int
  private var pending = Data()
  private var skipping = false

  public init(maxLineBytes: Int) {
    self.maxLineBytes = maxLineBytes
  }

  public mutating func append(_ data: Data) -> [Item] {
    var items: [Item] = []
    var rest = data[...]
    while let newline = rest.firstIndex(of: 0x0A) {
      let part = rest[rest.startIndex..<newline]
      rest = rest[rest.index(after: newline)...]
      if skipping {
        skipping = false
        continue
      }
      if pending.count + part.count > maxLineBytes {
        pending.removeAll()
        items.append(.tooLong)
        continue
      }
      pending.append(contentsOf: part)
      if let item = line() { items.append(item) }
    }
    if skipping { return items }
    pending.append(contentsOf: rest)
    if pending.count > maxLineBytes {
      pending.removeAll()
      skipping = true
      items.append(.tooLong)
    }
    return items
  }

  /// Call at end of input: returns a last line that had no "\n".
  public mutating func finish() -> [Item] {
    defer { skipping = false }
    if skipping { return [] }
    return line().map { [$0] } ?? []
  }

  private mutating func line() -> Item? {
    var bytes = pending
    pending = Data()
    if bytes.last == 0x0D { bytes.removeLast() }
    return bytes.isEmpty ? nil : .line(bytes)
  }
}
