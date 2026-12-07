import CryptoKit
import Foundation

/// SHA-256 hashes for blobs and for clip dedupe.
enum ContentHash {
  /// Lower-case hex SHA-256 of `data`.
  static func of(_ data: Data) -> String {
    hex(SHA256.hash(data: data))
  }

  /// The hash that says two copies are the same clip. It covers every item
  /// and every representation, so a copy that adds or drops a type, moves a
  /// type to another item, or lists its items in another order is a new
  /// clip. Types inside one item are sorted first, because the same item can
  /// list its types in a different order. Every count and part is
  /// length-prefixed, so no two different copies give the same byte stream.
  static func ofClip(_ items: [[PasteboardRepresentation]]) -> String {
    var hasher = SHA256()
    hasher.update(data: lengthPrefix(items.count))
    for item in items {
      hasher.update(data: lengthPrefix(item.count))
      for representation in item.sorted(by: { $0.type.rawValue < $1.type.rawValue }) {
        let type = Data(representation.type.rawValue.utf8)
        hasher.update(data: lengthPrefix(type.count))
        hasher.update(data: type)
        hasher.update(data: lengthPrefix(representation.data.count))
        hasher.update(data: representation.data)
      }
    }
    return hex(hasher.finalize())
  }

  /// A blob file name is exactly 64 lower-case hex digits. Anything else in
  /// the blob folder (a temp file from an atomic write, `.DS_Store`) is not
  /// a blob and the orphan sweep leaves it alone.
  static func isValid(_ name: String) -> Bool {
    name.utf8.count == 64
      && name.utf8.allSatisfy { (0x30...0x39).contains($0) || (0x61...0x66).contains($0) }
  }

  private static func lengthPrefix(_ count: Int) -> Data {
    withUnsafeBytes(of: UInt64(count).bigEndian) { Data($0) }
  }

  private static func hex(_ digest: SHA256.Digest) -> String {
    digest.map { String(format: "%02x", $0) }.joined()
  }
}
