import Foundation

extension ClipStore {
  /// A stored clip with every item and every type, in pasteboard order, with
  /// the bytes read from the database or the blob file. Paste writes all of
  /// it back, so the app that receives it can pick its best type.
  public func content(of clipID: Clip.ID) throws -> ClipContent {
    guard let clip = try clip(id: clipID) else { throw ClipStoreError.clipNotFound(clipID) }
    var items: [[PasteboardRepresentation]] = []
    for representation in try representations(clipID: clipID) {
      // `representations` is ordered by item, so a new item index starts a
      // new item.
      if representation.item >= items.count { items.append([]) }
      items[items.count - 1].append(
        PasteboardRepresentation(type: representation.type, data: try data(of: representation)))
    }
    return ClipContent(items: items, text: clip.text)
  }

  /// The clip that Ctrl+Cmd+digit pastes: index 0 is the newest copy, as in
  /// `recentClips`. `nil` when the history is shorter.
  public func recentContent(at index: Int) throws -> ClipContent? {
    guard index >= 0 else { return nil }
    let recent = try recentClips(limit: index + 1)
    guard recent.indices.contains(index) else { return nil }
    return try content(of: recent[index].id)
  }
}
