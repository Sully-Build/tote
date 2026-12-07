import Dispatch
import Testing

/// The smallest budget `expectWithinBudget` accepts. On a busy machine (CI,
/// or several worktrees building and testing at once) a body that takes
/// 0.1 ms was measured at 51 ms, and in-process parallel tests make a 70 ms
/// body take 500 ms. A budget under this fails on that noise, not on a real
/// slowdown, so the helper fails it on every run instead.
let minimumTimeBudget = Duration.milliseconds(250)

/// Runs `body` once and records a test issue when it takes longer than
/// `budget`. Use it for worst-case-input tests (AGENTS.md, Testing rules):
/// code that scans clip content or the store, fed the largest allowed input
/// and adversarial shapes such as one long line or no separators.
///
/// The failure it prevents: work that grows faster than its input (a
/// per-clip check on every row, a regex that backtracks) passes on small
/// fixtures and then takes seconds on a real history. Such code is slower by
/// orders of magnitude, so the budget only has to catch a blow-up, not a
/// small regression. Pick about 10 times the time the body takes in a full
/// `swift test` run (tests run in parallel, so that is slower than running
/// the test alone), and never less than `minimumTimeBudget`.
///
/// The body runs once, with no retry: many bodies write to a store, and a
/// second run of those would be fast for the wrong reason and hide a real
/// blow-up.
///
/// It uses `ContinuousClock`, which is monotonic, so a wall-clock change
/// during the run cannot make a slow body look fast. It cannot stop a body
/// that never returns; the per-step limit in `scripts/check.sh` does that.
/// The issue text holds only durations, never the input (rule 7).
@discardableResult
func expectWithinBudget<T>(
  _ budget: Duration,
  sourceLocation: SourceLocation = #_sourceLocation,
  _ body: () throws -> T
) rethrows -> T {
  let clock = ContinuousClock()
  let start = clock.now
  let result = try body()
  checkBudget(budget, elapsed: clock.now - start, sourceLocation: sourceLocation)
  return result
}

/// `expectWithinBudget` for an async body, such as a call through the
/// shelf's async `ShelfSource`.
///
/// The body and its child tasks run on a thread of their own, not on
/// Swift's shared pool. Swift Testing runs every test on that pool, and
/// CPU-heavy sync tests can hold all of its threads for seconds; a body
/// that suspends would then wait that long to resume (a 300 ms sleep was
/// measured at 12 s) and fail on queueing, not on its own work. Code bound
/// to an actor with its own executor, such as the main actor, still runs
/// there.
@discardableResult
func expectWithinBudget<T, Failure: Error>(
  _ budget: Duration,
  isolation: isolated (any Actor)? = #isolation,
  sourceLocation: SourceLocation = #_sourceLocation,
  _ body: () async throws(Failure) -> T
) async throws(Failure) -> T {
  let (result, elapsed): (T, Duration)
  if #available(macOS 15, *) {
    (result, elapsed) = try await withTaskExecutorPreference(BudgetExecutor()) {
      () async throws(Failure) -> (T, Duration) in try await timed(body)
    }
  } else {
    (result, elapsed) = try await timed(body)
  }
  checkBudget(budget, elapsed: elapsed, sourceLocation: sourceLocation)
  return result
}

/// Times `body` on the thread it runs on. The hops into the budget's own
/// thread and back to the caller can wait for the shared pool, so they are
/// left out of the time.
private func timed<T, Failure: Error>(
  isolation: isolated (any Actor)? = #isolation,
  _ body: () async throws(Failure) -> T
) async throws(Failure) -> (T, Duration) {
  let clock = ContinuousClock()
  let start = clock.now
  let result = try await body()
  return (result, clock.now - start)
}

/// Runs jobs on one serial dispatch queue. A serial queue gets a thread
/// from outside Swift's shared pool, so a busy pool cannot hold it up.
@available(macOS 15, *)
private final class BudgetExecutor: TaskExecutor {
  private let queue = DispatchQueue(label: "tote.tests.time-budget", qos: .userInitiated)

  func enqueue(_ job: consuming ExecutorJob) {
    let job = UnownedJob(job)
    let executor = asUnownedTaskExecutor()
    queue.async { job.runSynchronously(on: executor) }
  }
}

private func checkBudget(
  _ budget: Duration, elapsed: Duration, sourceLocation: SourceLocation
) {
  if budget < minimumTimeBudget {
    Issue.record(
      "budget of \(budget) is under the floor of \(minimumTimeBudget)",
      sourceLocation: sourceLocation
    )
  }
  if elapsed > budget {
    Issue.record(
      "took \(elapsed), over the budget of \(budget)",
      sourceLocation: sourceLocation
    )
  }
}
