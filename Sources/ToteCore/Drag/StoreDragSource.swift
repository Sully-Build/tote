import Foundation
import GRDB

/// Where a drag reads what a clip offers.
///
/// Synchronous on purpose: AppKit starts a drag only inside the mouse
/// event that began it, so the plan cannot wait for an async read. The read
/// is bounded (`DragPlanner.itemLimit`) and loads no blob bytes.
public protocol DragSource: Sendable {
  /// `nil` when the clip is gone or has nothing to drag.
  func dragPlan(for clipID: Clip.ID) throws -> DragPlan?
}

/// The drag source over the clip store.
public struct StoreDragSource: DragSource {
  public let store: ClipStore

  public init(store: ClipStore) {
    self.store = store
  }

  public func dragPlan(for clipID: Clip.ID) throws -> DragPlan? {
    guard let clip = try store.clip(id: clipID) else { return nil }
    let representations = try store.representations(
      clipID: clipID, itemsBelow: DragPlanner.itemLimit + 1)
    return DragPlanner.plan(
      kind: clip.kind, text: clip.text, isScreenshot: clip.isScreenshot,
      representations: representations)
  }
}

extension ClipStore {
  /// The clip's types of items `0..<itemsBelow` only, so a copy of 100,000
  /// files costs no more than the limit. Blob bytes are not read.
  func representations(clipID: Clip.ID, itemsBelow limit: Int) throws -> [StoredRepresentation] {
    try database.read { db in
      try Row.fetchAll(
        db,
        sql: """
          SELECT item, type, byte_count, data, blob_hash FROM clip_types
          WHERE clip_id = ? AND item < ? ORDER BY item, position
          """,
        arguments: [clipID, limit]
      ).map { row in
        let content: StoredRepresentation.Content
        if let hash: String = row["blob_hash"] {
          content = .blob(hash: hash, url: blobs.url(for: hash))
        } else {
          content = .inline(row["data"])
        }
        return StoredRepresentation(
          item: row["item"], type: PasteboardType(rawValue: row["type"]),
          byteCount: row["byte_count"], content: content)
      }
    }
  }
}
