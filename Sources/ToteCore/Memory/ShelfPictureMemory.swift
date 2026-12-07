import Foundation

/// What the card pictures keep in memory while the notch is closed (R14b).
///
/// Open, the shared `PictureCache` holds up to 48 MB of card pictures
/// (S18). Closed, nobody sees them: in the R14 benchmark 28 MB of
/// thumbnails and 19 MB of file pictures stayed while closed, and the
/// footprint stayed near 100 MB although 18 MB was in use. At close the
/// cache keeps only the pictures of the first cards, the ones the next
/// open shows in its first frame (no flash of a plain icon), and malloc is
/// asked to give freed pages back a moment later, once the closing views
/// have let go of theirs.
@MainActor public final class ShelfPictureMemory {
  /// The cards whose pictures stay. The open shelf is at most half the
  /// screen wide with 240 pt cards: under 8 cards on a 3,840 pt screen.
  public static let keptCards = 12
  /// How long after the close malloc is asked to give pages back: after
  /// the close animation and the views' teardown. The scheduler decides
  /// when (a reopen before then cancels it); `background` runs it.
  public static let reliefDelay: Duration = .seconds(2)

  let cache: PictureCache
  private let filePictures: FilePictures?
  private let relief: any MemoryRelief
  private let scheduler: any NotchScheduler
  private var pendingRelief: (any NotchCancellable)?
  private let background: @Sendable (@escaping @Sendable () -> Void) -> Void

  public init(
    cache: PictureCache, filePictures: FilePictures?,
    relief: any MemoryRelief = MallocMemoryRelief(),
    scheduler: any NotchScheduler = TaskNotchScheduler(),
    background: @escaping @Sendable (@escaping @Sendable () -> Void) -> Void = { work in
      DispatchQueue.global(qos: .utility).async(execute: work)
    }
  ) {
    self.background = background
    self.cache = cache
    self.filePictures = filePictures
    self.relief = relief
    self.scheduler = scheduler
  }

  /// The notch closed. `firstCards`: the cards the next open shows first,
  /// in order; only the first `keptCards` count.
  public func notchClosed(firstCards: [ShelfCard]) {
    var keys: [NSObject] = []
    for card in firstCards.prefix(Self.keptCards) {
      if case .image(let image?) = card.content { keys.append(PictureCache.key(for: image)) }
      if let url = card.firstFileURL, let key = filePictures?.cacheKey(url, size: .card) {
        keys.append(key)
      }
    }
    cache.trim(keeping: keys)
    pendingRelief?.cancel()
    // Off the main thread: it walks every malloc zone, which can take a
    // while after a long expanded-view session (review round 1).
    pendingRelief = scheduler.schedule(after: Self.reliefDelay) { [relief, background] in
      background { relief.relieve() }
    }
  }

  /// The notch opened again: the memory is in use, nothing to give back.
  public func notchOpened() {
    pendingRelief?.cancel()
    pendingRelief = nil
  }
}
