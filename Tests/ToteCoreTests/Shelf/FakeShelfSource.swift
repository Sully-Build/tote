import Foundation
import os

@testable import ToteCore

/// An in-memory `ShelfSource` for `ShelfModel` tests. It filters like the
/// store on the parts the model uses (terms in text, kinds, favourites,
/// category), and it can hold page calls until the test releases them, so a
/// test can make an old search answer after a newer one.
final class FakeShelfSource: ShelfSource {
  private struct State {
    var clips: [Clip] = []
    var categories: [ClipCategory] = []
    var members: [ClipCategory.ID: Set<Clip.ID>] = [:]
    var queries: [SearchQuery] = []
    var calls: [(query: SearchQuery, cursor: SearchCursor?)] = []
    var holding = false
    var held: [(query: SearchQuery, continuation: CheckedContinuation<Void, Never>)] = []
    var failing = false
    /// Writes (S12) throw while this is set; reads still work.
    var failingWrites = false
    /// Only `setMember` throws (a create that works, then an add that fails).
    var failingMembers = false
    var writes: [Write] = []
    /// R6: deleted clips with their categories, until put back.
    var trash: [Clip.ID: (clip: Clip, categories: [ClipCategory.ID])] = [:]
    var failingDeletes = false
    var holdingDeletes = false
    var heldDeletes: [CheckedContinuation<Void, Never>] = []
    /// R14b: the picture an image clip's item carries, and a file clip's
    /// first file.
    var images: [Clip.ID: ShelfImage] = [:]
    var firstFiles: [Clip.ID: URL] = [:]
    /// R14d: clips the source handed out with their text (pages and
    /// `items`), and ids handed out alone (`ids`).
    var itemsRead = 0
    var idsRead = 0
    /// R14d review 1: `items` calls wait until `releaseItems()`.
    var holdingItems = false
    var heldItems: [CheckedContinuation<Void, Never>] = []
  }

  /// A write the shelf asked for, in order (S12).
  enum Write: Equatable {
    case favourite(Clip.ID, Bool)
    case pinned(Clip.ID, Bool)
    case create(String, CategoryColor?)
    case rename(ClipCategory.ID, String)
    case recolour(ClipCategory.ID, CategoryColor?)
    case delete(ClipCategory.ID)
    case member(Clip.ID, ClipCategory.ID, Bool)
    // R6
    case deleteClip(Clip.ID)
    case restore(Clip.ID)
    case purge(Clip.ID)
  }

  private let state = OSAllocatedUnfairLock(initialState: State())

  struct Failure: Error {}

  init(_ clips: [Clip] = [], categories: [ClipCategory] = []) {
    state.withLock {
      $0.clips = clips
      $0.categories = categories
    }
  }

  /// Every query the shelf sent, in order.
  var queries: [SearchQuery] { state.withLock { $0.queries } }

  /// R14d: how many clips the source read with their text and card
  /// extras (every page and `items` call), and how many ids it read alone.
  var itemsRead: Int { state.withLock { $0.itemsRead } }
  var idsRead: Int { state.withLock { $0.idsRead } }

  /// Every page call, in the order it reached the source, with its cursor.
  var calls: [(query: SearchQuery, cursor: SearchCursor?)] { state.withLock { $0.calls } }

  func set(clips: [Clip]) { state.withLock { $0.clips = clips } }
  /// A store change made outside the shelf (a copy, a sweep, Clear
  /// history), R14d.
  func changeClips(_ change: (inout [Clip]) -> Void) {
    state.withLockUnchecked { change(&$0.clips) }
  }
  func set(categories: [ClipCategory]) { state.withLock { $0.categories = categories } }
  func add(_ clip: Clip.ID, to category: ClipCategory.ID) {
    state.withLock { _ = $0.members[category, default: []].insert(clip) }
  }
  func set(image: ShelfImage, for id: Clip.ID) { state.withLock { $0.images[id] = image } }
  func set(firstFile: URL, for id: Clip.ID) { state.withLock { $0.firstFiles[id] = firstFile } }
  func set(failing: Bool) { state.withLock { $0.failing = failing } }
  func set(failingWrites: Bool) { state.withLock { $0.failingWrites = failingWrites } }
  func set(failingMembers: Bool) { state.withLock { $0.failingMembers = failingMembers } }
  var writes: [Write] { state.withLock { $0.writes } }
  var categoryList: [ClipCategory] { state.withLock { $0.categories } }
  func members(of category: ClipCategory.ID) -> Set<Clip.ID> {
    state.withLock { $0.members[category] ?? [] }
  }
  /// Every clip that matches `query`, newest first, as paging to the end
  /// would show them. Not counted as a read (R14d tests use it as the
  /// expected answer).
  func ordered(_ query: SearchQuery = SearchQuery()) -> [Clip] {
    state.withLock { state in
      state.clips.filter { Self.matches($0, query, state.members) }
        .sorted { ($0.copiedAt, $0.id) > ($1.copiedAt, $1.id) }
    }
  }
  func clip(_ id: Clip.ID) -> Clip? { state.withLock { $0.clips.first { $0.id == id } } }

  /// From now on, page calls wait until `release(_:)`.
  func hold() { state.withLock { $0.holding = true } }

  /// Waits until `count` page calls are held.
  func waitForHeldCalls(_ count: Int) async {
    while state.withLock({ $0.held.count }) < count {
      await Task.yield()
    }
  }

  /// Lets the held page call for `query` answer. Held calls are found by
  /// query, not by arrival order, because concurrent loads may reach the
  /// source in any order.
  func release(_ query: SearchQuery) {
    let continuation = state.withLock { state -> CheckedContinuation<Void, Never>? in
      guard let index = state.held.firstIndex(where: { $0.query == query }) else { return nil }
      return state.held.remove(at: index).continuation
    }
    continuation?.resume()
  }

  /// Lets every held page call answer, and stops holding new ones.
  func releaseAll() {
    let held = state.withLock { state in
      defer {
        state.held.removeAll()
        state.holding = false
      }
      return state.held
    }
    for call in held { call.continuation.resume() }
  }

  func page(_ query: SearchQuery, limit: Int, after cursor: SearchCursor?) async throws
    -> ShelfPage
  {
    state.withLock {
      $0.queries.append(query)
      $0.calls.append((query, cursor))
    }
    // Check and park in one lock: with two, `releaseAll()` could run
    // between them and leave this call parked with nobody to resume it.
    await withCheckedContinuation { continuation in
      let parked = state.withLock { state -> Bool in
        guard state.holding else { return false }
        state.held.append((query, continuation))
        return true
      }
      if !parked { continuation.resume() }
    }
    let (clips, failing, members, categories, images, firstFiles) = state.withLock { state in
      (
        state.clips.filter { Self.matches($0, query, state.members) }, state.failing,
        state.members, state.categories, state.images, state.firstFiles
      )
    }
    if failing { throw Failure() }
    let sorted = clips.sorted { ($0.copiedAt, $0.id) > ($1.copiedAt, $1.id) }
    let start: Int
    if let cursor {
      start =
        sorted.firstIndex { ($0.copiedAt, $0.id) < (cursor.copiedAt, cursor.id) } ?? sorted.count
    } else {
      start = 0
    }
    let slice = Array(sorted[start...].prefix(limit))
    let hasMore = start + slice.count < sorted.count
    state.withLock { $0.itemsRead += slice.count }
    return ShelfPage(
      items: slice.map { Self.item($0, members, categories, images, firstFiles) },
      next: hasMore ? slice.last.map(SearchCursor.init(after:)) : nil)
  }

  private static func item(
    _ clip: Clip, _ members: [ClipCategory.ID: Set<Clip.ID>], _ categories: [ClipCategory],
    _ images: [Clip.ID: ShelfImage], _ firstFiles: [Clip.ID: URL]
  ) -> ShelfItem {
    ShelfItem(
      clip: clip, image: images[clip.id],
      categoryIDs: categories.sorted { ($0.position, $0.id) < ($1.position, $1.id) }
        .map(\.id).filter { members[$0]?.contains(clip.id) == true },
      firstFileURL: firstFiles[clip.id])
  }

  func ids(_ query: SearchQuery, after cursor: SearchCursor, through end: SearchCursor?)
    async throws -> [Clip.ID]
  {
    try state.withLockUnchecked { state in
      if state.failing { throw Failure() }
      let ids = state.clips
        .filter { clip in
          Self.matches(clip, query, state.members)
            && (clip.copiedAt, clip.id) < (cursor.copiedAt, cursor.id)
            && end.map { (clip.copiedAt, clip.id) >= ($0.copiedAt, $0.id) } ?? true
        }
        .sorted { ($0.copiedAt, $0.id) > ($1.copiedAt, $1.id) }
        .map(\.id)
      state.idsRead += ids.count
      return ids
    }
  }

  /// From now on, `items` calls wait until `releaseItems()`.
  func holdItems() { state.withLock { $0.holdingItems = true } }

  func waitForHeldItems(_ count: Int) async {
    while state.withLock({ $0.heldItems.count }) < count {
      await Task.yield()
    }
  }

  func releaseItems() {
    let held = state.withLock { state in
      defer {
        state.heldItems.removeAll()
        state.holdingItems = false
      }
      return state.heldItems
    }
    for continuation in held { continuation.resume() }
  }

  func items(_ ids: [Clip.ID]) async throws -> [ShelfItem] {
    await withCheckedContinuation { continuation in
      let parked = state.withLock { state -> Bool in
        guard state.holdingItems else { return false }
        state.heldItems.append(continuation)
        return true
      }
      if !parked { continuation.resume() }
    }
    return try state.withLockUnchecked { state in
      if state.failing { throw Failure() }
      let wanted = Set(ids)
      let clips = state.clips.filter { wanted.contains($0.id) }
      state.itemsRead += clips.count
      return clips.map {
        Self.item($0, state.members, state.categories, state.images, state.firstFiles)
      }
    }
  }

  func newest(limit: Int) async throws -> [Clip.ID] {
    try state.withLock { state in
      if state.failing { throw Failure() }
      return state.clips.sorted { ($0.copiedAt, $0.id) > ($1.copiedAt, $1.id) }.prefix(limit)
        .map(\.id)
    }
  }

  func categories() async throws -> [ClipCategory] {
    state.withLock { $0.categories }
  }

  func setFavourite(_ favourite: Bool, clipID: Clip.ID) async throws {
    try write(.favourite(clipID, favourite)) { state in
      if let index = state.clips.firstIndex(where: { $0.id == clipID }) {
        state.clips[index].isFavourite = favourite
      }
    }
  }

  func setPinned(_ pinned: Bool, clipID: Clip.ID) async throws {
    try write(.pinned(clipID, pinned)) { state in
      if let index = state.clips.firstIndex(where: { $0.id == clipID }) {
        state.clips[index].isPinned = pinned
      }
    }
  }

  func createCategory(name: String, color: CategoryColor?) async throws -> ClipCategory {
    try write(.create(name, color)) { state in
      let id = (state.categories.map(\.id).max() ?? 0) + 1
      let position = (state.categories.map(\.position).max() ?? -1) + 1
      let category = ClipCategory(id: id, name: name, position: position, color: color)
      state.categories.append(category)
      return category
    }
  }

  func renameCategory(id: ClipCategory.ID, to name: String) async throws {
    try write(.rename(id, name)) { state in
      if let index = state.categories.firstIndex(where: { $0.id == id }) {
        state.categories[index].name = name
      }
    }
  }

  func setCategoryColor(id: ClipCategory.ID, _ color: CategoryColor?) async throws {
    try write(.recolour(id, color)) { state in
      if let index = state.categories.firstIndex(where: { $0.id == id }) {
        state.categories[index].color = color
      }
    }
  }

  func deleteCategory(id: ClipCategory.ID) async throws {
    try write(.delete(id)) { state in
      state.categories.removeAll { $0.id == id }
      state.members[id] = nil
    }
  }

  func setMember(_ member: Bool, clipID: Clip.ID, categoryID: ClipCategory.ID) async throws {
    if state.withLock({ $0.failingMembers }) {
      state.withLock { $0.writes.append(.member(clipID, categoryID, member)) }
      throw Failure()
    }
    try write(.member(clipID, categoryID, member)) { state in
      if member {
        state.members[categoryID, default: []].insert(clipID)
      } else {
        state.members[categoryID]?.remove(clipID)
      }
    }
  }

  private func write<T: Sendable>(_ write: Write, _ change: @Sendable (inout State) -> T) throws
    -> T
  {
    try state.withLockUnchecked { state in
      state.writes.append(write)
      if state.failingWrites { throw Failure() }
      return change(&state)
    }
  }

  private static func matches(
    _ clip: Clip, _ query: SearchQuery, _ members: [ClipCategory.ID: Set<Clip.ID>]
  ) -> Bool {
    if !query.terms.isEmpty {
      let text = (clip.text ?? "").lowercased()
      if !query.terms.allSatisfy({ text.contains($0.lowercased()) }) { return false }
    }
    if !query.kinds.isEmpty, !query.kinds.contains(clip.kind) { return false }
    if query.favouritesOnly, !clip.isFavourite { return false }
    if let category = query.category, members[category]?.contains(clip.id) != true {
      return false
    }
    return true
  }
}

/// R6: delete, restore and purge, in memory. A restore puts back the clip
/// and its categories, as the store does.
extension FakeShelfSource: ClipDeleteSource {
  func set(failingDeletes: Bool) { state.withLock { $0.failingDeletes = failingDeletes } }

  /// From now on, deletes wait until `releaseDeletes()`.
  func holdDeletes() { state.withLock { $0.holdingDeletes = true } }

  func waitForHeldDeletes(_ count: Int) async {
    while state.withLock({ $0.heldDeletes.count }) < count {
      await Task.yield()
    }
  }

  func releaseDeletes() {
    let held = state.withLock { state in
      defer {
        state.heldDeletes.removeAll()
        state.holdingDeletes = false
      }
      return state.heldDeletes
    }
    for continuation in held { continuation.resume() }
  }

  /// The clips purged so far, in order.
  var purged: [Clip.ID] {
    state.withLock { $0.writes.compactMap { if case .purge(let id) = $0 { id } else { nil } } }
  }

  func delete(clipID: Clip.ID) async throws -> DeletedClip {
    await withCheckedContinuation { continuation in
      let parked = state.withLock { state -> Bool in
        guard state.holdingDeletes else { return false }
        state.heldDeletes.append(continuation)
        return true
      }
      if !parked { continuation.resume() }
    }
    return try state.withLockUnchecked { state in
      state.writes.append(.deleteClip(clipID))
      if state.failingDeletes { throw Failure() }
      guard let index = state.clips.firstIndex(where: { $0.id == clipID }) else {
        throw ClipStoreError.clipNotFound(clipID)
      }
      let clip = state.clips.remove(at: index)
      let categories = state.members.keys.filter { state.members[$0]?.contains(clipID) == true }
      for category in categories { state.members[category]?.remove(clipID) }
      state.trash[clipID] = (clip, categories.sorted())
      return DeletedClip(id: clipID, contentHash: clip.contentHash, tables: [], blobHashes: [])
    }
  }

  func restore(_ deleted: DeletedClip) async throws -> Clip.ID {
    try state.withLockUnchecked { state in
      state.writes.append(.restore(deleted.id))
      guard let (clip, categories) = state.trash.removeValue(forKey: deleted.id) else {
        throw ClipStoreError.clipNotFound(deleted.id)
      }
      // As the store: the same content copied again in the window gets
      // back the pin and the star, under its own (new) id.
      if let again = state.clips.firstIndex(where: { $0.contentHash == clip.contentHash }) {
        state.clips[again].isPinned = state.clips[again].isPinned || clip.isPinned
        state.clips[again].isFavourite = state.clips[again].isFavourite || clip.isFavourite
        return state.clips[again].id
      }
      state.clips.append(clip)
      for category in categories { state.members[category, default: []].insert(clip.id) }
      return clip.id
    }
  }

  func purge(_ deleted: DeletedClip) {
    state.withLock { $0.writes.append(.purge(deleted.id)) }
  }
}
