import CoreGraphics
import Foundation
import Testing
import os

@testable import ToteCore

/// Counts the requests to give freed memory back to macOS.
final class FakeMemoryRelief: MemoryRelief {
  private let threads = OSAllocatedUnfairLock(initialState: [Bool]())
  var calls: Int { threads.withLock { $0.count } }
  /// For each call, whether it ran on the main thread.
  var onMainThread: [Bool] { threads.withLock { $0 } }
  /// Counts calls, for a wait with no clock (ENV-8).
  let called = CountSignal()
  func relieve() {
    let main = Thread.isMainThread
    threads.withLock { $0.append(main) }
    called.add()
  }
}

/// R14b: when the notch closes, the card pictures leave memory except
/// those of the first cards (the ones that show at the next open, so they
/// draw in the first frame with no flash), and malloc is asked to give
/// freed pages back a moment later. In the R14 benchmark the picture cache
/// held 28 MB of thumbnails and 19 MB of file pictures while closed.
/// Checked by what stays in the cache and its bytes, not by time.
@MainActor @Suite(.timeLimit(.minutes(1))) struct ShelfPictureMemoryTests {
  typealias F = FilePictureFixtures

  /// Clip ids 1...30 (1 the newest): every 3rd an image, the one after it
  /// a file, the rest text.
  nonisolated static func kind(_ id: Int) -> ClipKind {
    id % 3 == 0 ? .image : id % 3 == 1 ? .file : .text
  }
  nonisolated static func image(_ id: Int) -> ShelfImage { .data(Data([UInt8(id), 7, 7, 7])) }
  nonisolated static func file(_ id: Int) -> URL {
    URL(fileURLWithPath: "/Users/ana/Work/file-\(id).pdf")
  }
  nonisolated static let thumbnailCost = 676_000

  let source: FakeShelfSource
  let cache = PictureCache()
  let maker = FakeFilePictureMaker()
  let relief = FakeMemoryRelief()
  let scheduler = FakeScheduler()
  let pictures: FilePictures
  let model: ShelfModel

  init() {
    var clips: [Clip] = []
    for id in 1...30 { clips.append(ShelfModelTests.clip(Clip.ID(id), kind: Self.kind(id))) }
    source = FakeShelfSource(clips)
    pictures = FilePictures(maker: maker, cache: cache)
    model = ShelfModel(
      source: source, now: { ShelfModelTests.now }, calendar: ShelfModelTests.calendar)
    model.filePictures = pictures
    // Inline: these tests check when the relief runs; where it runs is
    // `theReliefRunsOffTheMainThread`.
    model.pictureMemory = ShelfPictureMemory(
      cache: cache, filePictures: pictures, relief: relief, scheduler: scheduler,
      background: { $0() })
    for id in 1...30 {
      switch Self.kind(id) {
      case .image: source.set(image: Self.image(id), for: Clip.ID(id))
      case .file:
        source.set(firstFile: Self.file(id), for: Clip.ID(id))
        maker.set(Self.file(id), F.stamp(), picture: F.photo)
      default: break
      }
    }
  }

  /// Opens the notch, and every card draws its picture, as when the user
  /// scrolls through all 30.
  private func openAndShowEveryPicture() async {
    model.opened()
    await model.settle()
    for card in model.cards {
      if case .image(let image?) = card.content {
        cache.setObject(
          NSData(), forKey: PictureCache.key(for: image), cost: Self.thumbnailCost)
      }
      if let url = card.firstFileURL {
        _ = await pictures.load(url, size: .card, clipID: card.id)
      }
    }
  }

  private func hasPicture(_ id: Int) -> Bool {
    if Self.kind(id) == .image {
      return cache.object(forKey: PictureCache.key(for: Self.image(id))) != nil
    }
    if Self.kind(id) == .file {
      return pictures.current(Self.file(id), size: .card) == .picture(F.photo)
    }
    return false
  }

  @Test func closingKeepsOnlyTheFirstCardsPictures() async {
    await openAndShowEveryPicture()
    #expect((1...30).filter { Self.kind($0) != .text }.allSatisfy { hasPicture($0) })

    model.closed()

    let kept = ShelfPictureMemory.keptCards
    #expect(kept == 12)
    let withPictures = (1...30).filter { Self.kind($0) != .text }
    #expect(withPictures.filter { $0 <= kept }.allSatisfy { hasPicture($0) })
    #expect(withPictures.filter { $0 > kept }.allSatisfy { !hasPicture($0) })
    // Bytes: 4 thumbnails of the first 12 cards stay, of 10.
    let thumbnailBytes =
      (1...30).filter { Self.kind($0) == .image && hasPicture($0) }.count
      * Self.thumbnailCost
    #expect(thumbnailBytes == 4 * Self.thumbnailCost)
  }

  /// The first cards draw their pictures at once when the notch opens
  /// again: the view's first frame reads `current`, which answers.
  @Test func reopeningShowsTheFirstCardsPicturesAtOnce() async {
    await openAndShowEveryPicture()
    model.closed()
    let lookupsBefore = maker.lookupCalls.count

    model.opened()

    for id in 1...ShelfPictureMemory.keptCards where Self.kind(id) == .file {
      #expect(pictures.current(Self.file(id), size: .card) == .picture(F.photo))
    }
    #expect(maker.lookupCalls.count == lookupsBefore)
  }

  @Test func freedMemoryIsGivenBackAMomentAfterClosing() async {
    await openAndShowEveryPicture()
    model.closed()
    #expect(relief.calls == 0)

    scheduler.advance(by: ShelfPictureMemory.reliefDelay)

    #expect(relief.calls == 1)
  }

  /// Opening again first: nothing to give back, the shelf is in use.
  @Test func reopeningBeforeTheDelayCancelsIt() async {
    await openAndShowEveryPicture()
    model.closed()
    model.opened()

    scheduler.advance(by: ShelfPictureMemory.reliefDelay * 2)

    #expect(relief.calls == 0)
  }

  /// R14b review round 1: walking every malloc zone can take a while after
  /// a long session, so the relief runs on a background queue, never on the
  /// main thread that draws the notch.
  @Test func theReliefRunsOffTheMainThread() async {
    let relief = FakeMemoryRelief()
    let memory = ShelfPictureMemory(
      cache: PictureCache(), filePictures: nil, relief: relief, scheduler: scheduler)
    memory.notchClosed(firstCards: [])
    scheduler.advance(by: ShelfPictureMemory.reliefDelay)

    // A count wait (ENV-4, ENV-8): no clock; the suite's time limit is the
    // hang limit.
    await relief.called.wait(until: 1)
    #expect(relief.calls == 1)
    #expect(relief.onMainThread == [false])
  }

  /// Every close trims, also one with only the first page loaded.
  @Test func aCloseWithOnlyTheFirstPageAlsoTrims() async {
    await openAndShowEveryPicture()
    model.closed()
    await openAndShowEveryPicture()

    model.closed()

    #expect(!hasPicture(13) && !hasPicture(15))
    #expect(hasPicture(3) && hasPicture(4))
  }
}

/// The cache keeps only the keys asked for, with their objects.
struct PictureCacheTrimTests {
  struct Row: Sendable, CustomTestStringConvertible {
    let keep: [String]
    let left: [String]
    var testDescription: String { "keep \(keep) -> \(left)" }
  }

  @Test(arguments: [
    Row(keep: [], left: []),
    Row(keep: ["a"], left: ["a"]),
    Row(keep: ["a", "c"], left: ["a", "c"]),
    Row(keep: ["z"], left: []),
    Row(keep: ["a", "b", "c"], left: ["a", "b", "c"]),
  ])
  func trimKeepsOnlyTheKeysAskedFor(row: Row) {
    let cache = PictureCache()
    let keys = ["a", "b", "c"]
    let objects = keys.map { NSData(data: Data($0.utf8)) }
    for (key, object) in zip(keys, objects) {
      cache.setObject(object, forKey: key as NSString, cost: 10)
    }

    cache.trim(keeping: row.keep.map { $0 as NSString })

    for (key, object) in zip(keys, objects) {
      let stayed = cache.object(forKey: key as NSString)
      #expect((stayed != nil) == row.left.contains(key))
      if let stayed { #expect(ObjectIdentifier(stayed) == ObjectIdentifier(object)) }
    }
  }
}
