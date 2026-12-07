import Foundation
import os

@testable import ToteCore

/// An in-memory `ClipPreviewSource`. It can hold preview calls until the
/// test releases them, so a test can make an old clip's details answer
/// after the panel moved on.
final class FakePreviewSource: ClipPreviewSource {
  private struct State {
    var details: [Clip.ID: ClipPreviewDetail] = [:]
    var calls: [Clip.ID] = []
    var writes: [(category: ClipCategory.ID, member: Bool, clip: Clip.ID)] = []
    var holding = false
    var held: [(id: Clip.ID, continuation: CheckedContinuation<Void, Never>)] = []
    var failing = false
  }

  private let state = OSAllocatedUnfairLock(initialState: State())

  struct Failure: Error {}

  init(_ details: [Clip.ID: ClipPreviewDetail] = [:]) {
    state.withLock { $0.details = details }
  }

  /// Every clip whose details were asked for, in order.
  var calls: [Clip.ID] { state.withLock { $0.calls } }
  var writes: [(category: ClipCategory.ID, member: Bool, clip: Clip.ID)] {
    state.withLock { $0.writes }
  }

  func set(failing: Bool) { state.withLock { $0.failing = failing } }
  func hold() { state.withLock { $0.holding = true } }

  func waitForHeldCalls(_ count: Int) async {
    while state.withLock({ $0.held.count }) < count {
      await Task.yield()
    }
  }

  /// Lets the held call for `id` answer.
  func release(_ id: Clip.ID) {
    let continuation = state.withLock { state -> CheckedContinuation<Void, Never>? in
      guard let index = state.held.firstIndex(where: { $0.id == id }) else { return nil }
      return state.held.remove(at: index).continuation
    }
    continuation?.resume()
  }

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

  func preview(of clipID: Clip.ID) async throws -> ClipPreviewDetail {
    state.withLock { $0.calls.append(clipID) }
    await withCheckedContinuation { continuation in
      let parked = state.withLock { state -> Bool in
        guard state.holding else { return false }
        state.held.append((clipID, continuation))
        return true
      }
      if !parked { continuation.resume() }
    }
    return try state.withLock { state in
      if state.failing { throw Failure() }
      guard let detail = state.details[clipID] else { throw ClipStoreError.clipNotFound(clipID) }
      return detail
    }
  }

  func setCategory(_ categoryID: ClipCategory.ID, member: Bool, clipID: Clip.ID) async throws {
    try state.withLock { state in
      if state.failing { throw Failure() }
      state.writes.append((categoryID, member, clipID))
      if member {
        state.details[clipID]?.categoryIDs.insert(categoryID)
      } else {
        state.details[clipID]?.categoryIDs.remove(categoryID)
      }
    }
  }
}
