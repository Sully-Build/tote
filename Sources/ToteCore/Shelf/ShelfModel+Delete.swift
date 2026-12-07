import Foundation

/// The bar that shows in the notch after a delete (R6, user decision 1):
/// "Deleted · Undo". Every word is decided here; the view only draws it.
public struct ShelfUndo: Sendable, Equatable {
  public let clipID: Clip.ID
  public let message = "Deleted"
  public let button = "Undo"
  /// The key that does the same as the button.
  public let shortcut = "⌘Z"

  public init(clipID: Clip.ID) {
    self.clipID = clipID
  }
}

/// Deletes clips for the shelf and puts them back (R6). Behind a protocol
/// so `ShelfModel` tests run with a fake; the helper passes a
/// `StoreClipDeleter`.
public protocol ClipDeleteSource: Sendable {
  /// Deletes the clip now and returns what Undo needs to put it back.
  func delete(clipID: Clip.ID) async throws -> DeletedClip
  /// Puts the clip back. Returns its id (another id when the same content
  /// was copied again in the meantime, `ClipStore.restore(_:)`).
  func restore(_ deleted: DeletedClip) async throws -> Clip.ID
  /// Ends the undo window: removes Tote's own files of the clip (its blobs,
  /// its exports) unless it was put back. Synchronous, so the helper can
  /// still run it as it exits.
  func purge(_ deleted: DeletedClip)
}

/// The live `ClipDeleteSource`: the store, and the host action exports.
public struct StoreClipDeleter: ClipDeleteSource {
  public let store: ClipStore
  /// Where host actions wrote copies of the clip's image. `nil`: none.
  public let exporter: HostClipExporter?

  public init(store: ClipStore, exporter: HostClipExporter?) {
    self.store = store
    self.exporter = exporter
  }

  @concurrent
  public func delete(clipID: Clip.ID) async throws -> DeletedClip {
    try store.deleteForUndo(id: clipID)
  }

  @concurrent
  public func restore(_ deleted: DeletedClip) async throws -> Clip.ID {
    try store.restore(deleted)
  }

  /// A purge that fails leaves orphan blobs, which the next sweep removes.
  public func purge(_ deleted: DeletedClip) {
    try? store.purge(deleted)
    // A clip that was put back keeps its exports. One that cannot be read
    // keeps them too; the launch clean-up and the age sweep remove them.
    let gone: Bool
    do {
      gone = try store.clip(id: deleted.id) == nil
    } catch {
      gone = false
    }
    if gone { exporter?.removeExports(of: deleted.id) }
  }
}

/// Deleting one card, with Undo (R6). The card leaves the row at once and
/// the store deletes the clip at once (so the host's count, the shortcuts
/// and search never see it again). Undo puts back the whole clip for
/// `undoWindow`; the clip's files are purged when the window ends, the
/// notch closes, the helper exits, or a new delete replaces it.
extension ShelfModel {
  /// How long the "Deleted · Undo" bar shows (user decision 1: about 5 s).
  nonisolated public static let undoWindow: Duration = .seconds(5)

  struct PendingDelete {
    let id: Clip.ID
    let deletion: Task<DeletedClip?, Never>
    /// Set once the store's delete is done, so the helper can purge it as
    /// it exits without waiting.
    var deleted: DeletedClip?
    let timer: any NotchCancellable
  }

  /// Whether this shelf can delete clips (the card menu's Delete entry).
  public var canDelete: Bool { deleter != nil }

  /// Deletes a card: the selected one (Command-Delete, Delete) or the one
  /// a menu was opened on. Pinned and favourite cards delete the same way
  /// (user decision 3). The selection moves on only when the deleted card
  /// was the selected one.
  public func delete(_ id: Clip.ID) {
    // Behind the notice no card is shown, so none can be deleted.
    guard notice == nil, let deleter, let index = entries.firstIndex(where: { $0.id == id })
    else { return }
    // A new delete ends the old one's window: Undo is for the last delete.
    finishUndo()
    if selection == id {
      selection = Self.selection(afterDeleting: index, of: entries.map(\.id))
    }
    deletedIDs.insert(id)
    removeShown(id)
    // Its file pictures leave the memory cache now, not when the cache
    // happens to evict them (R8 closes R6's open point for file cards).
    filePictures?.forget(clipID: id)

    let deletion = Task { () -> DeletedClip? in try? await deleter.delete(clipID: id) }
    let timer = scheduler.schedule(after: Self.undoWindow) { [weak self] in self?.finishUndo() }
    pendingDelete = PendingDelete(id: id, deletion: deletion, deleted: nil, timer: timer)
    undo = ShelfUndo(clipID: id)
    run {
      guard let deleted = await deletion.value else {
        // The store kept the clip: show it again, with no bar.
        if self.pendingDelete?.id == id { self.dropPendingDelete() }
        self.deletedIDs.remove(id)
        self.refresh(changed: [id])
        return
      }
      if self.pendingDelete?.id == id { self.pendingDelete?.deleted = deleted }
      self.onHistoryChange?()
    }
  }

  /// The undo bar's button, and Command-Z: puts back the deleted clip in
  /// its place, with its pin, favourite and categories, and selects it.
  public func undoDelete() {
    guard let pending = dropPendingDelete(), let deleter else { return }
    run {
      guard let deleted = await pending.deletion.value else { return }
      let restored = try? await deleter.restore(deleted)
      await Self.purge(deleted, with: deleter)
      guard let restored else { return }
      self.deletedIDs.remove(pending.id)
      self.deletedIDs.remove(restored)
      self.selection = restored
      // Its pin, star and categories came back too (or went to the same
      // content copied again): read it wherever it is.
      self.refresh(changed: [restored])
      self.onHistoryChange?()
    }
  }

  /// Ends the undo window: the bar goes, and the clip's files go once the
  /// store's delete is done. The timer, a close of the notch and a new
  /// delete call it.
  public func finishUndo() {
    guard let pending = dropPendingDelete(), let deleter else { return }
    run {
      guard let deleted = await pending.deletion.value else { return }
      await Self.purge(deleted, with: deleter)
    }
  }

  /// `finishUndo()` for a helper that exits now: purges at once, without a
  /// task that would never run. A delete the store has not finished yet
  /// leaves orphan files, which the next launch removes.
  public func finishUndoNow() {
    guard let pending = dropPendingDelete(), let deleted = pending.deleted else { return }
    deleter?.purge(deleted)
  }

  /// The card selected after the card at `index` of `ids` is deleted: the
  /// next card, or the previous one when it was the last. `nil` when no
  /// card is left.
  nonisolated static func selection(afterDeleting index: Int, of ids: [Clip.ID]) -> Clip.ID? {
    guard ids.indices.contains(index) else { return nil }
    if index + 1 < ids.count { return ids[index + 1] }
    return index > 0 ? ids[index - 1] : nil
  }

  @discardableResult
  private func dropPendingDelete() -> PendingDelete? {
    guard let pending = pendingDelete else { return nil }
    pendingDelete = nil
    undo = nil
    pending.timer.cancel()
    return pending
  }

  /// Off the main actor: the purge waits on the database writer.
  @concurrent
  private static func purge(_ deleted: DeletedClip, with deleter: any ClipDeleteSource) async {
    deleter.purge(deleted)
  }
}
