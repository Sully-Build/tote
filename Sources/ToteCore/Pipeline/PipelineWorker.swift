import Foundation

/// Runs the pipeline's heavy work off the main actor (AGENTS.md rule 2:
/// the thread is a seam too). Production uses `SerialQueueWorker`; tests run
/// jobs at once or hold them, so no test waits on a real queue.
///
/// The failure it prevents: the pattern checks take about 0.45 s on 10 MB of
/// text (S4) and the store writes to disk. On the main thread that freezes
/// the notch on a big copy.
public protocol PipelineWorker: Sendable {
  /// Runs `job` off the main actor, then `then` with its result on the main
  /// actor. Jobs run one at a time, in the order given, so a sweep and an
  /// insert never race and clips are stored in copy order.
  func run<T: Sendable>(
    _ job: @escaping @Sendable () -> T, then: @escaping @MainActor @Sendable (T) -> Void)
}

/// The real worker: one serial dispatch queue, results back on the main
/// queue.
public final class SerialQueueWorker: PipelineWorker {
  private let queue: DispatchQueue

  public init(label: String = "tote.pipeline") {
    queue = DispatchQueue(label: label, qos: .utility)
  }

  public func run<T: Sendable>(
    _ job: @escaping @Sendable () -> T, then: @escaping @MainActor @Sendable (T) -> Void
  ) {
    queue.async {
      let result = job()
      DispatchQueue.main.async {
        MainActor.assumeIsolated { then(result) }
      }
    }
  }
}
