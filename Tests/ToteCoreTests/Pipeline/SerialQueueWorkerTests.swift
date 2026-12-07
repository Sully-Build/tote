import Foundation
import Testing

@testable import ToteCore

/// The real worker: jobs off the main thread, in order, results on the main
/// actor. It uses a private queue only; nothing system-wide.
@MainActor @Suite struct SerialQueueWorkerTests {
  final class Log: @unchecked Sendable {
    private let lock = NSLock()
    private var entries: [String] = []
    func add(_ entry: String) { lock.withLock { entries.append(entry) } }
    var all: [String] { lock.withLock { entries } }
  }

  @Test(.timeLimit(.minutes(1))) func jobsRunOffTheMainThreadInOrderAndAnswerOnIt() async {
    let worker = SerialQueueWorker(label: "tote.test.worker")
    let log = Log()
    await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
      for index in 0..<20 {
        worker.run(
          { () -> Bool in
            log.add("job \(index)")
            return Thread.isMainThread
          },
          then: { onMain in
            log.add("then \(index) main=\(Thread.isMainThread) jobOnMain=\(onMain)")
            if index == 19 { done.resume() }
          })
      }
    }

    let jobs = log.all.filter { $0.hasPrefix("job") }
    let thens = log.all.filter { $0.hasPrefix("then") }
    #expect(jobs == (0..<20).map { "job \($0)" })
    #expect(thens == (0..<20).map { "then \($0) main=true jobOnMain=false" })
  }
}
