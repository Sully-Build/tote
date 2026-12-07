import AppKit
import SwiftUI
import Testing
import os

@testable import ToteCore
@testable import ToteUI

/// Item R8: a file card asks for its picture when it shows and cancels the
/// request when it goes (scrolled away, shelf closed). A card in a window
/// that is never put on screen, with a fake maker that holds the request.
@MainActor @Suite(.timeLimit(.minutes(1))) struct FilePictureTaskTests {
  @Test func aCardThatLeavesCancelsItsPictureRequest() async throws {
    let maker = HoldingFilePictures()
    // No time limit in play: only the card leaving may cancel the request.
    let pictures = FilePictures(maker: maker) { _ in try await Task.sleep(for: .seconds(86_400)) }
    var resources = ShelfFixtures.resources
    resources.filePictures = pictures
    let card = ShelfCard(
      FilePictureSnapshotTests.item(url: FilePictureSnapshotTests.photo, names: ["a"], count: 1),
      now: ShelfFixtures.now, slot: nil)

    let host = NSHostingView(
      rootView: AnyView(
        ShelfCardView(card: card, isSelected: false, showsButtons: false, resources: resources)))
    let window = NSWindow(
      contentRect: CGRect(x: 0, y: 0, width: 300, height: 200), styleMask: .borderless,
      backing: .buffered, defer: true)
    window.contentView = host
    defer { window.contentView = nil }

    let asked = await Self.eventually { maker.calls == 1 }
    #expect(asked)
    guard asked else { return }

    // The card leaves the screen.
    host.rootView = AnyView(EmptyView())
    let cancelled = await Self.eventually { maker.cancels == 1 }
    #expect(cancelled)
    if !cancelled { maker.releaseAll() }
  }

  /// Waits on a count with a wall-clock hang limit (AGENTS.md ENV-4),
  /// letting the main run loop turn so SwiftUI can lay out and start tasks.
  static func eventually(_ condition: () -> Bool) async -> Bool {
    let clock = ContinuousClock()
    let deadline = clock.now + .seconds(10)
    while !condition() {
      if clock.now > deadline { return false }
      // The main run loop turns while this waits.
      try? await Task.sleep(for: .milliseconds(5))
    }
    return true
  }
}

/// Answers the lookup, then holds the picture until its task is cancelled.
final class HoldingFilePictures: FilePictureMaker {
  private struct State {
    var calls = 0
    var cancels = 0
    var held: CheckedContinuation<Void, Never>?
    var cancelled = false
  }

  private let state = OSAllocatedUnfairLock(initialState: State())

  var calls: Int { state.withLock { $0.calls } }
  var cancels: Int { state.withLock { $0.cancels } }

  func releaseAll() {
    state.withLock { state in
      defer { state.held = nil }
      return state.held
    }?.resume()
  }

  func lookup(_ url: URL) async -> FileLookup {
    .found(FileStamp(modified: nil, byteCount: 1, isFolder: false))
  }

  func picture(of url: URL, maxPixelSize: Int, iconOnly: Bool) async -> FilePicture? {
    state.withLock { $0.calls += 1 }
    await withTaskCancellationHandler {
      await withCheckedContinuation { continuation in
        let now = state.withLock { state -> Bool in
          if state.cancelled { return true }
          state.held = continuation
          return false
        }
        if now { continuation.resume() }
      }
    } onCancel: {
      state.withLock { state in
        state.cancels += 1
        state.cancelled = true
        defer { state.held = nil }
        return state.held
      }?.resume()
    }
    return nil
  }
}
