import Foundation
import Testing

@testable import ToteCore

/// The file picture loader (item R8), driven by `FakeFilePictureMaker`:
/// the cache key (path, modification date, size), the size caps, the time
/// limit, cancelling, a missing file, a folder, the preview size, and a
/// delete dropping a clip's pictures. Nothing here reads a real file.
@MainActor @Suite(.timeLimit(.minutes(1))) struct FilePicturesTests {
  typealias F = FilePictureFixtures

  let maker = FakeFilePictureMaker()

  /// The time limit's timer, fired by hand (ENV-5). Left alone it never
  /// fires, so the time limit plays no part however slow the machine is.
  let timer = ManualTimer()

  func pictures() -> FilePictures {
    FilePictures(maker: maker, sleep: timer.sleep)
  }

  // MARK: making and caching

  @Test func aCardPictureIsMadeOnceAtTheCardSizeAndThenComesFromTheCache() async {
    maker.set(F.report, F.stamp(), picture: F.photo)
    let pictures = pictures()
    #expect(pictures.current(F.report, size: .card) == nil)

    #expect(await pictures.load(F.report, size: .card, clipID: 1) == .picture(F.photo))
    #expect(
      maker.pictureCalls
        == [.init(url: F.report, maxPixelSize: FilePictureSize.card.maxPixelSize, iconOnly: false)])
    // Drawn at once next time, with no file access.
    #expect(pictures.current(F.report, size: .card) == .picture(F.photo))

    // Shown again: the file is checked again, the picture is not made again.
    #expect(await pictures.load(F.report, size: .card, clipID: 1) == .picture(F.photo))
    #expect(maker.lookupCalls.count == 2)
    #expect(maker.pictureCalls.count == 1)
  }

  struct Change: CustomTestStringConvertible, Sendable {
    let name: String
    let after: FileLookup
    var testDescription: String { name }
  }

  /// A file saved again gets a new picture: the cache key holds the
  /// modification date and the size, not only the path.
  @Test(arguments: [
    Change(name: "modified later", after: F.stamp(F.tuesday)),
    Change(name: "new size", after: F.stamp(bytes: 2_000)),
    Change(name: "date unknown now", after: F.stamp(nil)),
  ])
  func aChangedFileGetsANewPicture(change: Change) async {
    maker.set(F.report, F.stamp(), picture: F.photo)
    let pictures = pictures()
    #expect(await pictures.load(F.report, size: .card, clipID: 1) == .picture(F.photo))

    maker.set(F.report, change.after, picture: F.other)
    #expect(await pictures.load(F.report, size: .card, clipID: 1) == .picture(F.other))
    #expect(maker.pictureCalls.count == 2)
    #expect(pictures.current(F.report, size: .card) == .picture(F.other))
  }

  @Test func twoFilesWithTheSameStampAreTwoPictures() async {
    let other = URL(fileURLWithPath: "/Users/ana/Other.pdf")
    maker.set(F.report, F.stamp(), picture: F.photo)
    maker.set(other, F.stamp(), picture: F.other)
    let pictures = pictures()
    #expect(await pictures.load(F.report, size: .card, clipID: 1) == .picture(F.photo))
    #expect(await pictures.load(other, size: .card, clipID: 2) == .picture(F.other))
  }

  @Test func aFolderAsksForItsFinderIcon() async {
    maker.set(F.photos, F.stamp(folder: true), picture: F.icon)
    let pictures = pictures()
    #expect(await pictures.load(F.photos, size: .card, clipID: 1) == .picture(F.icon))
    #expect(maker.pictureCalls.map(\.iconOnly) == [true])
  }

  @Test func aMissingFileIsMissingAndNoPictureIsAskedFor() async {
    maker.set(F.report, .missing)
    let pictures = pictures()
    #expect(await pictures.load(F.report, size: .card, clipID: 1) == .missing)
    #expect(maker.pictureCalls.isEmpty)
    #expect(pictures.current(F.report, size: .card) == .missing)
  }

  @Test func anUnreadableFileOrOneQuickLookCannotDrawFails() async {
    let locked = URL(fileURLWithPath: "/Users/ana/Locked")
    maker.set(locked, .unreadable)
    maker.set(F.report, F.stamp(), picture: nil)
    let pictures = pictures()
    #expect(await pictures.load(locked, size: .card, clipID: 1) == .failed)
    #expect(await pictures.load(F.report, size: .card, clipID: 2) == .failed)
    #expect(pictures.current(F.report, size: .card) == .failed)
  }

  /// A file moved away after its picture was made: the card falls back.
  @Test func aFileThatWentAwayLosesItsPicture() async {
    maker.set(F.report, F.stamp(), picture: F.photo)
    let pictures = pictures()
    #expect(await pictures.load(F.report, size: .card, clipID: 1) == .picture(F.photo))
    maker.set(F.report, .missing)
    #expect(await pictures.load(F.report, size: .card, clipID: 1) == .missing)
    #expect(pictures.current(F.report, size: .card) == .missing)
  }

  /// The preview's picture is larger and is not kept: one is about 10 MB.
  @Test func aPreviewPictureIsLargerAndNotKept() async {
    maker.set(F.report, F.stamp(), picture: F.photo)
    let pictures = pictures()
    #expect(await pictures.load(F.report, size: .preview, clipID: 1) == .picture(F.photo))
    #expect(await pictures.load(F.report, size: .preview, clipID: 1) == .picture(F.photo))
    #expect(
      maker.pictureCalls.map(\.maxPixelSize)
        == [PreviewLimits.pictureMaxPixelSize, PreviewLimits.pictureMaxPixelSize])
    #expect(pictures.current(F.report, size: .preview) == nil)
    // The card's picture is its own.
    #expect(pictures.current(F.report, size: .card) == nil)
  }

  /// S18: a file picture counts its decoded bytes against the 48 MB
  /// budget. At cost 0 the budget would not see it, and 200 card pictures
  /// (about 1.1 MB each) would hold about 220 MB.
  @Test func aCardPictureCostsItsDecodedBytesInTheCache() async {
    let big = FilePicture(image: F.image(width: 260, height: 180), kind: .content)
    maker.set(F.report, F.stamp(), picture: big)
    let cache = PictureCache()
    let stored = CostLog()
    cache.onStore = { cost in stored.append(cost) }
    let pictures = FilePictures(maker: maker, cache: cache, sleep: timer.sleep)
    _ = await pictures.load(F.report, size: .card, clipID: 1)
    #expect(stored.all == [big.image.bytesPerRow * big.image.height])
    #expect(stored.all.first.map { $0 > 0 } == true)
    // A preview picture is not stored at all.
    _ = await pictures.load(F.report, size: .preview, clipID: 1)
    #expect(stored.all.count == 1)
  }

  @Test func cardPicturesShareTheCardPictureBudget() {
    let cache = PictureCache()
    let pictures = FilePictures(maker: maker, cache: cache, sleep: timer.sleep)
    #expect(pictures.cache === cache)
    #expect(cache.byteLimitInForce == 48 * 1_024 * 1_024)
  }

  // MARK: time limit

  /// A slow file gives up at the time limit and its request is cancelled.
  /// The test fires the timer by hand once the picture request is parked:
  /// no real clock, so load cannot change the result (ENV-5).
  @Test func aSlowPictureTimesOutAndIsCancelled() async {
    maker.set(F.report, F.stamp(), picture: F.photo)
    maker.holdPictures(.untilCancelled)
    let pictures = FilePictures(maker: maker, timeLimit: .seconds(5), sleep: timer.sleep)
    async let outcome = pictures.load(F.report, size: .card, clipID: 1)
    await maker.held.wait(until: 1)
    await timer.started.wait(until: 1)
    #expect(maker.cancels == 0)

    timer.fire()
    #expect(await outcome == .timedOut)
    // The loser was cancelled before `load` answered.
    #expect(maker.cancels == 1)
    #expect(timer.limits == [.seconds(5)])
    #expect(pictures.current(F.report, size: .card) == .timedOut)
  }

  /// A metadata read on a dead network disk ignores cancellation: the
  /// loader answers at the limit anyway and does not wait for it.
  @Test func aLookupThatNeverAnswersStillTimesOut() async {
    maker.holdLookups(.ignoringCancel)
    let pictures = pictures()
    async let outcome = pictures.load(F.report, size: .card, clipID: 1)
    await maker.held.wait(until: 1)
    await timer.started.wait(until: 1)

    timer.fire()
    #expect(await outcome == .timedOut)
    // The read is still stuck, and the answer did not wait for it.
    #expect(maker.heldCount == 1)
    maker.releaseAll()
  }

  @Test func theDefaultLimitIsFiveSeconds() {
    #expect(FilePictures.timeLimit == .seconds(5))
  }

  // MARK: cancelling

  /// The card scrolled away (SwiftUI cancels its task): the Quick Look
  /// request is cancelled too, and nothing is remembered. The count is
  /// checked at once, and again after `load` answers if the cancel came
  /// before the race's handler was in place (ENV-5).
  @Test func cancellingTheTaskCancelsTheRequest() async {
    maker.set(F.report, F.stamp(), picture: F.photo)
    maker.holdPictures(.untilCancelled)
    let pictures = pictures()
    let task = Task { await pictures.load(F.report, size: .card, clipID: 1) }
    await maker.held.wait(until: 1)

    task.cancel()
    // Most often the cancel has reached the fake by now, on this thread.
    // If the race was cancelled before it put its cancel handler in place
    // (a paused thread), the fake is cancelled a little later, when the
    // handler goes in: wait for that count, never for the clock (ENV-5
    // review 1). The wait ends at the suite's hang limit if no cancel
    // comes, and the fake is then let go so the test can finish.
    if maker.cancels == 0 { await maker.cancelled.wait(until: 1) }
    #expect(maker.cancels == 1)
    if maker.cancels == 0 { maker.releaseAll() }
    // `load` answered `nil`: cancelled, not an outcome.
    #expect(await task.value == nil)
    #expect(pictures.current(F.report, size: .card) == nil)
    #expect(timer.started.count == 1)
  }

  // MARK: delete (R6)

  @Test func forgettingAClipDropsItsPicturesFromTheCache() async {
    let other = URL(fileURLWithPath: "/Users/ana/Other.pdf")
    maker.set(F.report, F.stamp(), picture: F.photo)
    maker.set(other, F.stamp(), picture: F.other)
    let pictures = pictures()
    _ = await pictures.load(F.report, size: .card, clipID: 1)
    _ = await pictures.load(other, size: .card, clipID: 2)

    pictures.forget(clipID: 1)
    #expect(pictures.current(F.report, size: .card) == nil)
    #expect(pictures.current(other, size: .card) == .picture(F.other))
    // Shown again (Undo), it is made again.
    _ = await pictures.load(F.report, size: .card, clipID: 1)
    #expect(maker.pictureCalls.count == 3)
  }

  @Test func theAnswerTableIsBounded() async {
    let pictures = pictures()
    for index in 0...FilePictures.answerLimit {
      _ = await pictures.load(
        URL(fileURLWithPath: "/gone/\(index)"), size: .card, clipID: Int64(index))
    }
    // The table was emptied once it was full: the first answer is gone,
    // the last one is there.
    #expect(pictures.current(URL(fileURLWithPath: "/gone/0"), size: .card) == nil)
    #expect(
      pictures.current(
        URL(fileURLWithPath: "/gone/\(FilePictures.answerLimit)"), size: .card) == .missing)
  }
}

/// The costs the cache was given, in order.
final class CostLog: @unchecked Sendable {
  private let lock = NSLock()
  private var costs: [Int] = []

  func append(_ cost: Int) {
    lock.withLock { costs.append(cost) }
  }

  var all: [Int] { lock.withLock { costs } }
}
