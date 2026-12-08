import Foundation
import os

/// The memory cache of card pictures (S18): image cards' and file cards'
/// (item R8) share it, so the two together stay inside one byte budget.
/// Memory only: Tote writes no picture to disk. `NSCache` is safe to
/// use from any thread, and lets go of pictures when memory is short.
public final class PictureCache: @unchecked Sendable {
  /// Bitmap bytes kept (S18). By count alone, 200 screenshot thumbnails
  /// were about 135 MB, most of the helper's memory, kept while the shelf
  /// is closed. 48 MB is about 70 of them, or about 45 file pictures:
  /// more than the expanded grid shows at once.
  public static let byteLimit = 48 * 1_024 * 1_024
  public static let countLimit = 200

  /// Each picture with its cost, so `trim` can put kept ones back at the
  /// same cost.
  private final class Box {
    let object: AnyObject
    let cost: Int
    init(_ object: AnyObject, cost: Int) {
      self.object = object
      self.cost = cost
    }
  }

  private let cache = NSCache<NSObject, Box>()
  /// Sees the cost of every store, so tests can check each picture counts
  /// its decoded bytes against the budget (a cost of 0 would escape it).
  /// Set before the cache is used.
  nonisolated(unsafe) var onStore: (@Sendable (_ cost: Int) -> Void)?

  public init() {
    cache.countLimit = Self.countLimit
    cache.totalCostLimit = Self.byteLimit
  }

  public var byteLimitInForce: Int { cache.totalCostLimit }

  public func object(forKey key: NSObject) -> AnyObject? {
    cache.object(forKey: key)?.object
  }

  /// `cost` is the picture's decoded bytes.
  public func setObject(_ object: AnyObject, forKey key: NSObject, cost: Int) {
    onStore?(cost)
    cache.setObject(Box(object, cost: cost), forKey: key, cost: cost)
  }

  public func removeObject(forKey key: NSObject) {
    cache.removeObject(forKey: key)
  }

  /// Lets every picture go except those under `keys` (R14b: the notch
  /// closed; the first cards keep theirs so they draw at once next time).
  /// A picture stored by a load that finishes meanwhile may stay; the
  /// next close trims it.
  public func trim(keeping keys: [NSObject]) {
    let kept = keys.compactMap { key in cache.object(forKey: key).map { (key, $0) } }
    cache.removeAllObjects()
    for (key, box) in kept { cache.setObject(box, forKey: key, cost: box.cost) }
  }

  /// The key of an image card's picture: the file's URL, or the inline
  /// bytes (`NSData` equality compares every byte, so two small images
  /// never share a picture). File pictures use string keys, so the two
  /// never meet.
  public static func key(for image: ShelfImage) -> NSObject {
    switch image {
    case .file(let url): url as NSURL
    case .data(let data): data as NSData
    }
  }
}

/// Pictures of files for file cards and the preview panel (item R8).
///
/// Every request runs off the main actor, under `timeLimit`, and stops
/// when its task is cancelled (the card scrolled away, the preview moved
/// on): a file on a slow or dead network disk must never hold up the
/// shelf, and a fast scroll through 1,000 file cards must not leave 1,000
/// Quick Look requests running. Card pictures are kept in the shared
/// `PictureCache` under the file's path, modification date and size, so a
/// file saved again gets a new picture. Preview pictures are not kept:
/// one is about 10 MB and would push out many card pictures; the panel
/// holds the one it shows.
@MainActor public final class FilePictures {
  /// How long one request (metadata and picture) may take. Quick Look
  /// draws a large PDF page or a video frame in well under a second on a
  /// local disk; 5 s leaves room for a slow external disk, while a dead
  /// network disk falls back to the plain icon soon enough.
  public static let timeLimit: Duration = .seconds(5)
  /// Answers remembered for `current(_:size:)`. Past it they are dropped
  /// together (a card then shows the plain icon until its request
  /// answers again), so a long session cannot grow the table without end.
  static let answerLimit = 1_000

  private struct AnswerKey: Hashable {
    let path: String
    let size: FilePictureSize
  }

  private enum Answer {
    /// In the cache under this key, while the cache keeps it.
    case cached(String)
    case outcome(FilePictureOutcome)
  }

  private final class Entry: Sendable {
    let picture: FilePicture
    init(_ picture: FilePicture) { self.picture = picture }
  }

  public let cache: PictureCache
  private let maker: any FilePictureMaker
  private let timeLimit: Duration
  /// `nil`: the real clock, `Task.sleep` called directly (B3).
  private let sleep: (@Sendable (Duration) async throws -> Void)?
  private var answers: [AnswerKey: Answer] = [:]
  /// The cache keys each clip's card used, so a deleted clip's pictures
  /// can leave the cache at once (R6).
  private var keysByClip: [Clip.ID: Set<String>] = [:]

  /// - Parameter sleep: waits out the time limit; tests pass one that
  ///   returns when they fire it, or never. `nil` (production) calls
  ///   `Task.sleep` directly. Never a closure that wraps `Task.sleep`: with
  ///   one in the initializer's default, Swift 6.2.3 debug builds aborted
  ///   the process ("freed pointer was not the last allocation") when the
  ///   picture won and the sleep was cancelled (R8, W2, B3).
  public init(
    maker: any FilePictureMaker, cache: PictureCache = PictureCache(),
    timeLimit: Duration = FilePictures.timeLimit,
    sleep: (@Sendable (Duration) async throws -> Void)? = nil
  ) {
    self.maker = maker
    self.cache = cache
    self.timeLimit = timeLimit
    self.sleep = sleep
  }

  /// The last answer for this file, at once and with no file access, so a
  /// card scrolled back into view draws its picture in the first frame.
  /// `nil`: no answer yet, or the cache let the picture go.
  public func current(_ url: URL, size: FilePictureSize) -> FilePictureOutcome? {
    switch answers[AnswerKey(path: url.path, size: size)] {
    case .cached(let key):
      (cache.object(forKey: key as NSString) as? Entry).map { .picture($0.picture) }
    case .outcome(let outcome):
      outcome
    case nil:
      nil
    }
  }

  /// Checks the file and makes its picture (or takes it from the cache).
  /// `nil` when the calling task was cancelled first.
  public func load(_ url: URL, size: FilePictureSize, clipID: Clip.ID) async
    -> FilePictureOutcome?
  {
    let maker = maker
    let cache = cache
    let result = await TimeLimit.run(limit: timeLimit, sleep: sleep) {
      () -> (FilePictureOutcome, String?) in
      let stamp: FileStamp
      switch await maker.lookup(url) {
      case .missing: return (.missing, nil)
      case .unreadable: return (.failed, nil)
      case .found(let found): stamp = found
      }
      let key = size == .card ? Self.cacheKey(url, stamp: stamp, size: size) : nil
      if let key, let entry = cache.object(forKey: key as NSString) as? Entry {
        return (.picture(entry.picture), key)
      }
      // Timed out or cancelled while the metadata was read: no picture.
      if Task.isCancelled { return (.failed, nil) }
      guard
        let picture = await maker.picture(
          of: url, maxPixelSize: size.maxPixelSize, iconOnly: FilePictureRules.iconOnly(stamp))
      else { return (.failed, nil) }
      if let key {
        cache.setObject(Entry(picture), forKey: key as NSString, cost: picture.cost)
      }
      return (.picture(picture), key)
    }
    let outcome: FilePictureOutcome
    let key: String?
    switch result {
    case .cancelled: return nil
    case .timedOut: (outcome, key) = (.timedOut, nil)
    case .value(let value): (outcome, key) = value
    }
    remember(outcome, key: key, for: AnswerKey(path: url.path, size: size), clipID: clipID)
    return outcome
  }

  /// The cache key of the card picture of the file at `url`, if one was
  /// made: what `current` reads. `nil` when there is none.
  public func cacheKey(_ url: URL, size: FilePictureSize) -> NSObject? {
    guard case .cached(let key) = answers[AnswerKey(path: url.path, size: size)] else {
      return nil
    }
    return key as NSString
  }

  /// A deleted clip's card pictures leave the cache (R6 open point). The
  /// same file on another card is made again when that card next shows.
  public func forget(clipID: Clip.ID) {
    for key in keysByClip.removeValue(forKey: clipID) ?? [] {
      cache.removeObject(forKey: key as NSString)
    }
  }

  private func remember(
    _ outcome: FilePictureOutcome, key: String?, for answerKey: AnswerKey, clipID: Clip.ID
  ) {
    if answers.count >= Self.answerLimit || keysByClip.count >= Self.answerLimit {
      answers.removeAll()
      keysByClip.removeAll()
    }
    if let key {
      answers[answerKey] = .cached(key)
      keysByClip[clipID, default: []].insert(key)
    } else if case .picture = outcome {
      // A preview picture: not kept, so not remembered either.
      answers[answerKey] = nil
    } else {
      answers[answerKey] = .outcome(outcome)
    }
  }

  /// One version of one file at one size. A new modification date or size
  /// is a new key, so a changed file never shows its old picture.
  nonisolated static func cacheKey(_ url: URL, stamp: FileStamp, size: FilePictureSize) -> String {
    let modified = stamp.modified.map { String($0.timeIntervalSinceReferenceDate) } ?? "-"
    let bytes = stamp.byteCount.map { String($0) } ?? "-"
    return [
      "file-picture", url.path, modified, bytes, String(stamp.isFolder),
      String(size.maxPixelSize),
    ].joined(separator: "\u{0}")
  }
}

/// The result of work run under a time limit.
enum TimeLimited<Value: Sendable>: Sendable {
  case value(Value)
  case timedOut
  case cancelled
}

enum TimeLimit {
  /// Runs `work` and answers with its value, or `.timedOut` once `sleep`
  /// returns, or `.cancelled` when the calling task is cancelled, whichever
  /// comes first. It never waits for `work` to end: a metadata read on a
  /// dead network disk can block its thread for minutes and ignores
  /// cancellation. The losing side is cancelled. `sleep` `nil` waits with
  /// `Task.sleep`, called here and not through a closure value (B3).
  static func run<Value: Sendable>(
    limit: Duration, sleep: (@Sendable (Duration) async throws -> Void)?,
    _ work: @escaping @Sendable () async -> Value
  ) async -> TimeLimited<Value> {
    let once = OnceAnswer<TimeLimited<Value>>()
    return await withTaskCancellationHandler {
      await withCheckedContinuation { continuation in
        let worker = Task { once.finish(.value(await work())) }
        let timer = Task {
          let ranOut: Bool
          if let sleep {
            ranOut = (try? await sleep(limit)) != nil
          } else {
            ranOut = (try? await Task.sleep(for: limit)) != nil
          }
          if ranOut { once.finish(.timedOut) }
        }
        once.install(continuation) {
          worker.cancel()
          timer.cancel()
        }
      }
    } onCancel: {
      once.finish(.cancelled)
    }
  }
}

/// Resumes one continuation once, with the first answer given, whichever
/// side gives it and in whatever order the continuation and the answer
/// arrive.
final class OnceAnswer<Value: Sendable>: Sendable {
  private struct State: Sendable {
    var continuation: CheckedContinuation<Value, Never>?
    var answer: Value?
    var done = false
    var onFinish: (@Sendable () -> Void)?
  }

  private let state = OSAllocatedUnfairLock(initialState: State())

  /// `onFinish` runs once, when the answer is given.
  func install(
    _ continuation: CheckedContinuation<Value, Never>,
    onFinish: @escaping @Sendable () -> Void = {}
  ) {
    let answer = state.withLock { state -> Value? in
      if let answer = state.answer {
        return answer
      }
      state.continuation = continuation
      state.onFinish = onFinish
      return nil
    }
    if let answer {
      onFinish()
      continuation.resume(returning: answer)
    }
  }

  func finish(_ answer: Value) {
    let waiting = state.withLock {
      state -> (CheckedContinuation<Value, Never>?, (@Sendable () -> Void)?)? in
      guard !state.done else { return nil }
      state.done = true
      state.answer = answer
      defer {
        state.continuation = nil
        state.onFinish = nil
      }
      return (state.continuation, state.onFinish)
    }
    guard let waiting else { return }
    waiting.1?()
    waiting.0?.resume(returning: answer)
  }
}
