/// Cuts clip text to the size the protocol lets cross stdio.
///
/// `Clip.text` holds at most 16384 UTF-16 code units (AGENTS.md rule 4;
/// `maxLength` in the schema). Both decoders refuse longer text, and the
/// generated Swift encoder refuses to send it, so the helper must cut first.
/// A cut at a raw UTF-16 offset can split a surrogate pair or a combining
/// sequence and send half an emoji or a letter without its accent, so the
/// cut is always on a `Character` boundary at or under the limit.
public enum WireText {
  /// `maxLength` of `Clip.text` in `protocol/tote.schema.json`.
  public static let limit = 16384

  /// Returns the longest run of whole characters from the start of `text`
  /// that fits in `limit` UTF-16 code units.
  public static func cut(_ text: String, toUTF16 limit: Int = WireText.limit) -> String {
    guard text.utf16.count > limit else { return text }
    var units = 0
    var end = text.startIndex
    for character in text {
      let size = character.utf16.count
      if units + size > limit { break }
      units += size
      end = text.index(after: end)
    }
    return String(text[..<end])
  }
}

extension ToteProtocol.Clip {
  /// A clip ready to send to the host, with its text cut to the limit.
  /// Build every outgoing clip with this, so no path can send text the
  /// encoder then refuses.
  public static func forHost(
    id: String, kind: ToteProtocol.ClipKind, text: String?, paths: [String],
    sourceApp: String? = nil, tags: [ToteProtocol.ClipTag]? = nil
  ) -> Self {
    Self(
      id: id, kind: kind, text: text.map { WireText.cut($0) }, paths: paths,
      sourceApp: sourceApp, tags: tags)
  }
}
