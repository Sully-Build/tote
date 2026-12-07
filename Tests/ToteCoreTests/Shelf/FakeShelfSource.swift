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

  /// Every page call, in the order it reached the source, with its cursor.
  var calls: [(query: SearchQuery, cursor: SearchCursor?)] { state.withLock { $0.calls } }

  func set(clips: [Clip]) { state.withLock { $0.clips = clips } }
  func set(categories: [ClipCategory]) { state.withLock { $0.categories = categories } }
  func add(_ clip: Clip.ID, to category: ClipCategory.ID) {
    state.withLock { _ = $0.members[category, default: []].insert(clip) }
  }
  func set(failing: Bool) { state.withLock { $0.failing = failing } }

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
    let (clips, failing) = state.withLock { state in
      (state.clips.filter { Self.matches($0, query, state.members) }, state.failing)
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
    return ShelfPage(
      items: slice.map { ShelfItem(clip: $0) },
      next: hasMore ? slice.last.map(SearchCursor.init(after:)) : nil)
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
    state.withLock { state in
      if let index = state.clips.firstIndex(where: { $0.id == clipID }) {
        state.clips[index].isFavourite = favourite
      }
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
