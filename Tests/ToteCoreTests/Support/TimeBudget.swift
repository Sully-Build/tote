import Darwin
import Dispatch
import Testing
import os

/// The smallest budget `expectWithinBudget` accepts. A budget close to the
/// body's real work fails on small noise (a slower core, a cold cache) and
/// not on a real slowdown, so the helper fails a lower one on every run.
let minimumTimeBudget = Duration.milliseconds(250)

/// Runs `body` once and records a test issue when its work takes more than
/// `budget` of CPU time. Use it for worst-case-input tests (AGENTS.md,
/// Testing rules): code that scans clip content or the store, fed the
/// largest allowed input and adversarial shapes such as one long line or no
/// separators.
///
/// The failure it prevents: work that grows faster than its input (a
/// per-clip check on every row, a regex that backtracks) passes on small
/// fixtures and then takes seconds on a real history. Such code is slower by
/// orders of magnitude, so the budget only has to catch a blow-up, not a
/// small regression. Pick about 10 times the time the body takes in a full
/// `swift test` run, and never less than `minimumTimeBudget`.
///
/// CPU time, not wall time (ENV-4): with several agents building and
/// testing at once (load average over 100), a body waits for a free core,
/// and wall time grew past budgets with no change in the code. CPU time
/// counts only the work, so load cannot fail the check, while a blow-up is
/// still work. A sync body runs on one thread from start to end, so that
/// thread's CPU time is the body's work. Work the body hands to another
/// thread and waits for is not counted; every body checked today does its
/// work on the calling thread (SQLite through GRDB's `DatabaseQueue` runs
/// there too), and the mutations in `run/items/ENV-4.md` prove each one.
///
/// The body runs once, with no retry: many bodies write to a store, and a
/// second run of those would be fast for the wrong reason and hide a real
/// blow-up. With CPU time a retry is not needed.
///
/// It cannot stop a body that never returns; the per-step limit in
/// `scripts/check.sh` does that. The issue text holds only durations, never
/// the input (rule 7).
@discardableResult
func expectWithinBudget<T>(
  _ budget: Duration,
  sourceLocation: SourceLocation = #_sourceLocation,
  _ body: () throws -> T
) rethrows -> T {
  let (result, work) = try measureWork(body)
  expectWork(work, within: budget, sourceLocation: sourceLocation)
  return result
}

/// `expectWithinBudget` for an async body, such as a call through the
/// shelf's async `ShelfSource`.
///
/// The body and its child tasks run on a thread of their own, not on
/// Swift's shared pool. Swift Testing runs every test on that pool, and
/// CPU-heavy sync tests can hold all of its threads for seconds. The CPU
/// time of every piece of work on that thread is added up, so the body's
/// own work counts, including its child tasks and `@concurrent` calls, and
/// time spent suspended or waiting for a core does not. Code bound to an
/// actor with its own executor, such as the main actor, still runs there
/// and is not counted. Child tasks run one at a time on that one thread, so
/// a body must not block a thread to wait for its own child task (it would
/// hang until the `check.sh` step limit).
@discardableResult
func expectWithinBudget<T, Failure: Error>(
  _ budget: Duration,
  isolation: isolated (any Actor)? = #isolation,
  sourceLocation: SourceLocation = #_sourceLocation,
  _ body: () async throws(Failure) -> T
) async throws(Failure) -> T {
  let (result, work) = try await measureWork(body)
  expectWork(work, within: budget, sourceLocation: sourceLocation)
  return result
}

/// What a body cost: `cpu` is checked against budgets; `wall` is only
/// reported, so a log shows how much of the time was waiting.
struct Work {
  var cpu: Duration
  var wall: Duration
}

/// Runs `body` once and returns its value with its work, without a check.
/// For a benchmark that reports numbers and checks them with `expectWork`.
func measureWork<T>(_ body: () throws -> T) rethrows -> (T, Work) {
  let clock = ContinuousClock()
  let start = (wall: clock.now, cpu: threadCPUTime())
  let result = try body()
  return (result, Work(cpu: threadCPUTime() - start.cpu, wall: clock.now - start.wall))
}

/// `measureWork` for an async body; see the async `expectWithinBudget`.
/// On macOS 14, which has no task executor preference, the body runs on
/// the shared pool and its wall time stands in for its CPU time.
func measureWork<T, Failure: Error>(
  isolation: isolated (any Actor)? = #isolation,
  _ body: () async throws(Failure) -> T
) async throws(Failure) -> (T, Work) {
  guard #available(macOS 15, *) else {
    let (result, wall) = try await timed(body)
    return (result, Work(cpu: wall, wall: wall))
  }
  let executor = BudgetExecutor()
  let (result, wall) = try await withTaskExecutorPreference(executor) {
    () async throws(Failure) -> (T, Duration) in try await timed(body)
  }
  return (result, Work(cpu: await executor.cpuTime(), wall: wall))
}

/// Wall time of `body` on the thread it runs on. The hops into the
/// budget's own thread and back to the caller can wait seconds for the
/// shared pool, so they are left out; the number is only reported.
private func timed<T, Failure: Error>(
  isolation: isolated (any Actor)? = #isolation,
  _ body: () async throws(Failure) -> T
) async throws(Failure) -> (T, Duration) {
  let clock = ContinuousClock()
  let start = clock.now
  let result = try await body()
  return (result, clock.now - start)
}

/// Records an issue when `work` used more CPU time than `budget`, or when
/// `budget` is under `minimumTimeBudget`.
func expectWork(
  _ work: Work, within budget: Duration, sourceLocation: SourceLocation = #_sourceLocation
) {
  if budget < minimumTimeBudget {
    Issue.record(
      "budget of \(budget) is under the floor of \(minimumTimeBudget)",
      sourceLocation: sourceLocation
    )
  }
  if work.cpu > budget {
    Issue.record(
      "used \(work.cpu) of CPU time (\(work.wall) on the wall clock), over the budget of \(budget)",
      sourceLocation: sourceLocation
    )
  }
}

/// CPU time the calling thread has used since it started. Time the thread
/// spends waiting for a core, sleeping or blocked does not count.
func threadCPUTime() -> Duration {
  .nanoseconds(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID))
}

/// Runs jobs on one serial dispatch queue and adds up the CPU time each job
/// uses. A serial queue gets a thread from outside Swift's shared pool, so
/// a busy pool cannot hold it up. It may use a different thread for each
/// job, so the time is read around each job, not across the whole body.
@available(macOS 15, *)
private final class BudgetExecutor: TaskExecutor {
  private let queue = DispatchQueue(label: "tote.tests.time-budget", qos: .userInitiated)
  private let cpu = OSAllocatedUnfairLock(initialState: Duration.zero)

  func enqueue(_ job: consuming ExecutorJob) {
    let job = UnownedJob(job)
    let executor = asUnownedTaskExecutor()
    queue.async { [cpu] in
      let start = threadCPUTime()
      job.runSynchronously(on: executor)
      let used = threadCPUTime() - start
      cpu.withLock { $0 += used }
    }
  }

  /// The CPU time of every job run so far. Read on the queue, so it comes
  /// after the job that finished the body has added its time.
  func cpuTime() async -> Duration {
    await withCheckedContinuation { continuation in
      queue.async { [cpu] in continuation.resume(returning: cpu.withLock { $0 }) }
    }
  }
}
