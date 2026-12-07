import CoreGraphics
import Foundation
import os

@testable import ToteCore

/// An in-memory `FilePictureMaker`: no file is read and Quick Look never
/// runs. It counts every call and every cancel, and can hold calls until
/// the test releases them (a slow disk), with or without honouring
/// cancellation (a metadata read on a dead network disk ignores it).
final class FakeFilePictureMaker: FilePictureMaker {
  struct PictureCall: Equatable {
    let url: URL
    let maxPixelSize: Int
    let iconOnly: Bool
  }

  enum Hold {
    case none
    /// Waits until cancelled (or released).
    case untilCancelled
    /// Waits until released, whatever happens to the task.
    case ignoringCancel
  }

  private struct State {
    var lookups: [URL: FileLookup] = [:]
    var pictures: [URL: FilePicture] = [:]
    var lookupCalls: [URL] = []
    var pictureCalls: [PictureCall] = []
    var cancels = 0
    var holdLookups = Hold.none
    var holdPictures = Hold.none
    var held: [UUID: CheckedContinuation<Void, Never>] = [:]
    var cancelled: Set<UUID> = []
  }

  private let state = OSAllocatedUnfairLock(initialState: State())
  /// Counts calls parked by a hold. An `.untilCancelled` call is counted
  /// only once its cancel handler is in place, so a cancel after this
  /// signal reaches the fake at once, on the cancelling thread.
  let held = CountSignal()
  /// Counts cancels that reached a parked call.
  let cancelled = CountSignal()

  func set(_ url: URL, _ lookup: FileLookup, picture: FilePicture? = nil) {
    state.withLock {
      $0.lookups[url] = lookup
      $0.pictures[url] = picture
    }
  }

  func holdLookups(_ hold: Hold) { state.withLock { $0.holdLookups = hold } }
  func holdPictures(_ hold: Hold) { state.withLock { $0.holdPictures = hold } }

  var lookupCalls: [URL] { state.withLock { $0.lookupCalls } }
  var pictureCalls: [PictureCall] { state.withLock { $0.pictureCalls } }
  var cancels: Int { state.withLock { $0.cancels } }
  var heldCount: Int { state.withLock { $0.held.count } }

  func releaseAll() {
    let held = state.withLock { state in
      defer {
        state.held.removeAll()
        state.holdLookups = .none
        state.holdPictures = .none
      }
      return Array(state.held.values)
    }
    for continuation in held { continuation.resume() }
  }

  func lookup(_ url: URL) async -> FileLookup {
    let hold = state.withLock { state in
      state.lookupCalls.append(url)
      return state.holdLookups
    }
    await wait(hold)
    return state.withLock { $0.lookups[url] ?? .missing }
  }

  func picture(of url: URL, maxPixelSize: Int, iconOnly: Bool) async -> FilePicture? {
    let hold = state.withLock { state in
      state.pictureCalls.append(
        PictureCall(url: url, maxPixelSize: maxPixelSize, iconOnly: iconOnly))
      return state.holdPictures
    }
    await wait(hold)
    if Task.isCancelled { return nil }
    return state.withLock { $0.pictures[url] }
  }

  private func wait(_ hold: Hold) async {
    switch hold {
    case .none:
      return
    case .ignoringCancel:
      await withCheckedContinuation { continuation in
        state.withLock { $0.held[UUID()] = continuation }
        held.add()
      }
    case .untilCancelled:
      let id = UUID()
      await withTaskCancellationHandler {
        await withCheckedContinuation { continuation in
          let resumeNow = state.withLock { state -> Bool in
            if state.cancelled.contains(id) { return true }
            state.held[id] = continuation
            return false
          }
          if resumeNow { continuation.resume() } else { held.add() }
        }
      } onCancel: {
        let continuation = state.withLock { state in
          state.cancels += 1
          state.cancelled.insert(id)
          return state.held.removeValue(forKey: id)
        }
        continuation?.resume()
        cancelled.add()
      }
    }
  }
}

enum FilePictureFixtures {
  static func image(width: Int = 8, height: Int = 6, gray: CGFloat = 0.5) -> CGImage {
    let context = CGContext(
      data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
      space: CGColorSpace(name: CGColorSpace.sRGB)!,
      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.setFillColor(CGColor(gray: gray, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    return context.makeImage()!
  }

  static let photo = FilePicture(image: image(gray: 0.2), kind: .content)
  static let other = FilePicture(image: image(gray: 0.8), kind: .content)
  static let icon = FilePicture(image: image(width: 4, height: 4), kind: .icon)

  static let monday = Date(timeIntervalSinceReferenceDate: 800_000_000)
  static let tuesday = monday.addingTimeInterval(86_400)

  static func stamp(
    _ modified: Date? = monday, bytes: Int64? = 1_000, folder: Bool = false
  ) -> FileLookup {
    .found(FileStamp(modified: modified, byteCount: bytes, isFolder: folder))
  }

  static let report = URL(fileURLWithPath: "/Users/ana/Report.pdf")
  static let photos = URL(fileURLWithPath: "/Users/ana/Photos")
}
