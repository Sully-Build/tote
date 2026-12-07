import Foundation

/// Reads the text in image clips that wait for OCR and stores it, so search
/// finds text inside screenshots and images (DESIGN.md section 2).
///
/// One image at a time, off the main actor. The queue is the store's
/// `OCRState.pending` rows, so a restart loses nothing: the helper calls
/// `drain()` at launch and after each new image clip.
///
/// Logs nothing: OCR text is clip content (AGENTS.md rule 7).
public actor OCRWorker {
  public struct Limits: Sendable, Equatable {
    /// Larger images fail without a read. A huge image can take Vision many
    /// seconds and a lot of memory, and the user rarely searches inside one.
    public var maxImageBytes: Int
    /// A read that takes longer is cancelled, so one image cannot block
    /// every image after it. It counts as a failed try (see `attempts`).
    public var timeLimit: Duration

    public init(maxImageBytes: Int = 64 * 1024 * 1024, timeLimit: Duration = .seconds(30)) {
      self.maxImageBytes = maxImageBytes
      self.timeLimit = timeLimit
    }
  }

  private let store: ClipStore
  private let recognizer: any TextRecognizer
  private let limits: Limits
  private let sleep: @Sendable (Duration) async throws -> Void
  private var isDraining = false

  /// - Parameter sleep: waits out the time limit. Tests pass a fake so no
  ///   test waits for real time.
  public init(
    store: ClipStore, recognizer: any TextRecognizer, limits: Limits = Limits(),
    sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
  ) {
    self.store = store
    self.recognizer = recognizer
    self.limits = limits
    self.sleep = sleep
  }

  /// Reads waiting image clips, newest first, until none waits. Returns how
  /// many it recorded. A call made while a drain runs returns 0 at once: the
  /// running drain asks the store for the next clip after each one, so it
  /// also reads images stored after it began.
  ///
  /// A failed read is tried once more (`attempts`); then the clip is
  /// `failed` and never read again.
  ///
  /// Cancelling the task stops the drain and leaves the current clip
  /// waiting, so the next drain reads it. A store error stops the drain; the
  /// clips stay waiting for the next drain.
  @discardableResult
  public func drain() async -> Int {
    guard !isDraining else { return 0 }
    isDraining = true
    defer { isDraining = false }

    var recorded = 0
    while !Task.isCancelled {
      guard let id = try? store.nextClipAwaitingOCR() else { return recorded }
      let outcome: OCROutcome
      do {
        outcome = try await read(clipID: id)
      } catch {
        // Only cancellation reaches here; every other failure is an outcome.
        return recorded
      }
      do {
        try store.recordOCR(outcome, clipID: id)
        recorded += 1
      } catch ClipStoreError.clipNotFound {
        continue  // deleted while it was read
      } catch {
        return recorded
      }
    }
    return recorded
  }

  /// The outcome for one clip. Throws only `CancellationError`, when the
  /// drain task is cancelled.
  private func read(clipID: Clip.ID) async throws -> OCROutcome {
    let representations: [StoredRepresentation]
    do {
      representations = try store.representations(clipID: clipID)
    } catch {
      return .failed
    }
    guard let picked = OCRImagePicker.pick(representations),
      picked.byteCount <= limits.maxImageBytes
    else { return .failed }

    let image: OCRImage =
      switch picked.content {
      case .inline(let data): .data(data)
      case .blob(_, let url): .file(url)
      }
    for _ in 1...Self.attempts {
      do {
        switch try await readWithinTimeLimit(image) {
        case .text(let text): return .read(text)
        case .timedOut: break
        }
      } catch TextRecognitionError.unreadableImage {
        return .failed
      } catch {
        if Task.isCancelled { throw CancellationError() }
      }
    }
    return .failed
  }

  /// Reads per clip. A failure that may pass gets one more read: Vision can
  /// fail with an `e5rtError` while its text model loads (S14), and the
  /// first read in a process can pass the time limit while the model loads
  /// (37.7 s measured on a busy machine, then 0.1 s). The cancelled first
  /// read waits for Vision to stop, so the second read usually runs warm.
  /// Not more than one: a bad image must not hold the queue for long.
  /// An image Vision cannot decode (`unreadableImage`) gets no second read.
  static let attempts = 2

  private enum TimedRead: Sendable {
    case text(String)
    case timedOut
  }

  private func readWithinTimeLimit(_ image: OCRImage) async throws -> TimedRead {
    let recognizer = recognizer
    let sleep = sleep
    let limit = limits.timeLimit
    return try await withThrowingTaskGroup(of: TimedRead.self) { group in
      group.addTask { .text(try await recognizer.recognizeText(in: image)) }
      group.addTask {
        try await sleep(limit)
        return .timedOut
      }
      // Whichever ends first wins; the other is cancelled. The group waits
      // for the cancelled read to stop before it returns.
      defer { group.cancelAll() }
      guard let first = try await group.next() else { return .timedOut }
      return first
    }
  }
}
