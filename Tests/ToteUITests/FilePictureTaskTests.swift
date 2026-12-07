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
    let pictures = FilePictures(maker: maker, sleep: neverFires)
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

    // Counted waits, no clock (ENV-5): SwiftUI starts and cancels the
    // card's task on its own schedule, however loaded the machine is.
    await maker.parked.wait(until: 1)
    #expect(maker.calls == 1)

    // The card leaves the screen.
    host.rootView = AnyView(EmptyView())
    await maker.cancelled.wait(until: 1)
    #expect(maker.cancels == 1)
    if maker.cancels == 0 { maker.releaseAll() }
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
  /// Requests parked with their cancel handler in place.
  let parked = UICountSignal()
  let cancelled = UICountSignal()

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
        if now { continuation.resume() } else { parked.add() }
      }
    } onCancel: {
      state.withLock { state in
        state.cancels += 1
        state.cancelled = true
        defer { state.held = nil }
        return state.held
      }?.resume()
      cancelled.add()
    }
    return nil
  }
}
