import Foundation

/// How a clip is pasted (DESIGN.md section 2: paste as plain text,
/// uppercase, lowercase or capitalised).
public enum PasteVariant: Sendable, Hashable, CaseIterable {
  case original, plainText, uppercase, lowercase, capitalised
}

/// A clip's stored data, ready to write back.
public struct ClipContent: Sendable, Equatable {
  public var items: [[PasteboardRepresentation]]
  public var text: String?

  public init(items: [[PasteboardRepresentation]], text: String?) {
    self.items = items
    self.text = text
  }
}

/// What Tote writes to the pasteboard for a clip and a variant.
public enum PasteContent {
  /// The type a text variant writes. Only plain text: a rich type (RTF,
  /// HTML) would paste the original case and formatting back.
  public static let plainTextType = PasteboardType("public.utf8-plain-text")

  /// Never written back. The writer adds its own own-write marker; and a
  /// never-stored marker (AGENTS.md rule 6) on a paste would tell other
  /// clipboard managers to skip a copy the user chose to paste.
  static let notWrittenBack: Set<PasteboardType> = PasteboardType.neverStored.union([
    .toteOwnWrite
  ])

  /// The items to write, or `nil` when there is nothing to write: no item
  /// with data, or a text variant of a clip with no text (an image, a
  /// file). `nil` must leave the pasteboard alone, so the user's clipboard
  /// is never cleared for nothing.
  public static func items(for content: ClipContent, variant: PasteVariant) -> [CapturedCopy.Item]?
  {
    switch variant {
    case .original:
      let items = content.items.compactMap { item -> CapturedCopy.Item? in
        let kept = item.filter { !notWrittenBack.contains($0.type) }
        guard !kept.isEmpty else { return nil }
        return CapturedCopy.Item(
          representations: kept.map { CapturedCopy.Representation(type: $0.type, data: $0.data) })
      }
      return items.isEmpty ? nil : items
    case .plainText, .uppercase, .lowercase, .capitalised:
      guard let text = content.text, !text.isEmpty else { return nil }
      let written: String
      switch variant {
      case .uppercase: written = text.uppercased()
      case .lowercase: written = text.lowercased()
      // Each word: first letter upper case, the rest lower case. Not
      // localized, so the result does not change with the user's language.
      case .capitalised: written = text.capitalized
      default: written = text
      }
      return [
        CapturedCopy.Item(representations: [
          CapturedCopy.Representation(type: plainTextType, data: Data(written.utf8))
        ])
      ]
    }
  }
}
