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
  /// Asked to give freed memory back after a drain that read images.
  private let relief: (any MemoryRelief)?
  /// `nil`: the real clock.
  private let sleep: (@Sendable (Duration) async throws -> Void)?
  /// The pause between two reads of one drain (R14c).
  public nonisolated let pacing: OCRPacing
  /// Waits out the pause. `nil`: the real clock. Tests pass a fake.
  private let pause: (@Sendable (Duration) async throws -> Void)?
  /// No read starts while the notch is open (R14c rule A). `nil`: never
  /// held.
  public nonisolated let hold: OCRHold?
  private var isDraining = false
  /// The first drain of this worker (one per helper launch) gives failed
  /// reads that may pass their one more try.
  private var requeuedRetries = false

  /// - Parameter sleep: waits out the time limit. Tests pass a fake so no
  ///   test waits for real time. `nil` (production) calls `Task.sleep`
  ///   directly: with the old default closure `{ try await Task.sleep(for:
  ///   $0) }`, Swift 6.2.3 debug builds crashed ("freed pointer was not the
  ///   last allocation") when the read won and the sleep was cancelled, as
  ///   soon as the actor had any static stored property (W2).
  public init(
    store: ClipStore, recognizer: any TextRecognizer, limits: Limits = Limits(),
    relief: (any MemoryRelief)? = nil, pacing: OCRPacing = .none, hold: OCRHold? = nil,
    pause: (@Sendable (Duration) async throws -> Void)? = nil,
    sleep: (@Sendable (Duration) async throws -> Void)? = nil
  ) {
    self.store = store
    self.recognizer = recognizer
    self.limits = limits
    self.relief = relief
    self.pacing = pacing
    self.hold = hold
    self.pause = pause
    self.sleep = sleep
  }

  /// The helper's worker: the real Vision reader, memory given back, a
  /// pause between reads, and no read while the notch is open (R14c). `ToteHelper` and the memory benchmark
  /// both use it, so the benchmark measures what the helper runs.
  public static func live(store: ClipStore, hold: OCRHold?) -> OCRWorker {
    OCRWorker(
      store: store, recognizer: VisionTextRecognizer(), relief: MallocMemoryRelief(),
      pacing: .betweenReads, hold: hold)
  }

  /// Reads waiting image clips, newest first, until none waits. Returns how
  /// many it recorded. A call made while a drain runs returns 0 at once: the
  /// running drain asks the store for the next clip after each one, so it
  /// also reads images stored after it began.
  ///
  /// A failed read is tried once more (`attempts`); then the clip is
  /// `failed`. If the failure may pass (`OCROutcome.failedForNow`), the
  /// first drain of the next launch's worker reads it once more; never
  /// again after that.
  ///
  /// Cancelling the task stops the drain and leaves the current clip
  /// waiting, so the next drain reads it. A store error stops the drain; the
  /// clips stay waiting for the next drain.
  @discardableResult
  public func drain() async -> Int {
    guard !isDraining else { return 0 }
    isDraining = true
    defer { isDraining = false }
    if !requeuedRetries {
      requeuedRetries = true
      // A store error only loses the retry for this launch.
      _ = try? store.requeueOCRRetries()
    }

    var recorded = 0
    // Vision's buffers are freed after each read, but malloc keeps the
    // pages (R14: 28 to 46 MB after 20 screenshots). Once per drain that
    // read something.
    defer { if recorded > 0 { relief?.relieve() } }
    // R14c: true once Vision read in this drain; the next Vision read
    // waits `pacing.gap` first, outside the Vision gate.
    var visionRead = false
    while !Task.isCancelled {
      guard let id = try? store.nextClipAwaitingOCR() else { return recorded }
      let outcome: OCROutcome
      do {
        // R14c rule A: no read starts while the notch is open. A read
        // under way when it opened has finished and been stored.
        if let hold, hold.isOpen {
          try await hold.untilClosed()
          // The wait can be long: the clip may be gone, or a newer one
          // waits.
          continue
        }
        if visionRead && pacing.gap > .zero {
          try await waitBetweenReads()
          visionRead = false
          // A pause is long: the clip may be gone, or a newer one waits.
          continue
        }
        let result = try await read(clipID: id)
        outcome = result.outcome
        visionRead = result.usedVision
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

  /// The pause between two Vision reads (R14c): Vision's memory falls
  /// back, then malloc is asked to give the freed pages back. It holds no
  /// Vision gate, so a text capture that comes now runs at once. Throws
  /// `CancellationError` when the drain is cancelled.
  private func waitBetweenReads() async throws {
    if let pause {
      try await pause(pacing.gap)
    } else {
      try await Task.sleep(for: pacing.gap)
    }
    relief?.relieve()
  }

  /// The outcome for one clip, and whether Vision read it (a clip with no
  /// image to read costs Vision nothing). Throws only `CancellationError`,
  /// when the drain task is cancelled.
  private func read(clipID: Clip.ID) async throws -> (outcome: OCROutcome, usedVision: Bool) {
    let representations: [StoredRepresentation]
    do {
      representations = try store.representations(clipID: clipID)
    } catch {
      return (.failedForNow, false)  // a store read can pass
    }
    guard let picked = OCRImagePicker.pick(representations),
      picked.byteCount <= limits.maxImageBytes
    else { return (.failed, false) }

    let image: OCRImage =
      switch picked.content {
      case .inline(let data): .data(data)
      case .blob(_, let url): .file(url)
      }
    var attempt = 1
    while true {
      let outcome = try await tryOnce(image)
      if let outcome { return (outcome, true) }
      if attempt == Self.attempts { return (.failedForNow, true) }
      attempt += 1
    }
  }

  /// One read: the outcome, or `nil` for a failure that may pass. Throws
  /// only `CancellationError`.
  private func tryOnce(_ image: OCRImage) async throws -> OCROutcome? {
    let result: TimedRead
    do {
      result = try await readWithinTimeLimit(image)
    } catch TextRecognitionError.unreadableImage {
      return .failed
    } catch {
      if Task.isCancelled { throw CancellationError() }
      return nil
    }
    switch result {
    case .text(let text): return .read(text)
    case .timedOut: return nil
    }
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
        if let sleep {
          try await sleep(limit)
        } else {
          try await Task.sleep(for: limit)
        }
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
