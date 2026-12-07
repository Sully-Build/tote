import Foundation

@testable import ToteCore

/// Runs each job at once, on the caller's thread (the main actor in these
/// tests), so a test sees the result as soon as the copy is polled.
final class ImmediateWorker: PipelineWorker {
  func run<T: Sendable>(
    _ job: @escaping @Sendable () -> T, then: @escaping @MainActor @Sendable (T) -> Void
  ) {
    let result = job()
    MainActor.assumeIsolated { then(result) }
  }
}

/// Holds jobs until the test runs them, to prove what runs off the main
/// actor and in which order.
final class HeldWorker: PipelineWorker, @unchecked Sendable {
  // Only touched from the main actor in tests.
  private var held: [() -> Void] = []

  var count: Int { held.count }

  func run<T: Sendable>(
    _ job: @escaping @Sendable () -> T, then: @escaping @MainActor @Sendable (T) -> Void
  ) {
    held.append {
      let result = job()
      MainActor.assumeIsolated { then(result) }
    }
  }

  func runAll() {
    let jobs = held
    held = []
    for job in jobs { job() }
  }
}

/// Everything a pipeline test needs, with every system part faked.
@MainActor final class PipelineRig {
  typealias P = ToteProtocol

  let pasteboard = FakePasteboard()
  let frontmost = FakeFrontmostApp(SourceApp(bundleID: "com.apple.TextEdit", name: "TextEdit"))
  let captureClock = FakeCaptureClock()
  let pollTicker = FakeTicker()
  let sweepTicker = FakeTicker()
  let storeClock: ManualClock
  let store: ClipStore
  let worker: any PipelineWorker
  let pipeline: CapturePipeline
  private(set) var events: [PipelineEvent] = []
  private(set) var changes = 0

  init(store: ClipStore, clock: ManualClock, worker: any PipelineWorker = ImmediateWorker()) {
    self.store = store
    self.storeClock = clock
    self.worker = worker
    pipeline = CapturePipeline(
      pasteboard: pasteboard, frontmost: frontmost, clock: captureClock, ticker: pollTicker,
      store: store, worker: worker, sweepTicker: sweepTicker)
    pipeline.onEvent = { [unowned self] in events.append($0) }
    pipeline.onChange = { [unowned self] in changes += 1 }
  }

  static func inMemory(worker: any PipelineWorker = ImmediateWorker()) throws -> PipelineRig {
    let clock = ManualClock()
    return PipelineRig(
      store: try StoreFixtures.inMemoryStore(clock: clock), clock: clock, worker: worker)
  }

  /// Another app copies plain text.
  func copyText(_ text: String, extra: [(PasteboardType, Data?)] = []) {
    pasteboard.copy([(.plainText, Data(utf8: text))] + extra)
  }

  /// One poll of the watcher, as its 250 ms timer would.
  func poll() { pollTicker.fire() }

  func settings(_ change: (inout P.Settings) -> Void = { _ in }) -> P.Settings {
    var settings = P.Settings.defaults
    change(&settings)
    return settings
  }

  var lastEvent: PipelineEvent? { events.last }

  func storedTexts() throws -> [String?] {
    try store.recentClips(limit: 100).map(\.text)
  }
}
