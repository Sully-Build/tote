import Foundation
import Testing

/// Proves `expectWithinBudget` can fail. A budget check that never fails
/// would let a quadratic search or a backtracking regex land green.
///
/// The four `withKnownIssue` tests here are the expected known issues in
/// every `swift test` run; the run's summary line counts them.
@Suite struct TimeBudgetTests {
  @Test func bodyUnderTheBudgetRecordsNoIssue() {
    expectWithinBudget(.seconds(5)) {}
  }

  @Test func returnsTheValueOfTheBody() {
    let value = expectWithinBudget(.seconds(5)) { 6 * 7 }
    #expect(value == 42)
  }

  @Test func bodyOverTheBudgetRecordsAnIssue() {
    withKnownIssue {
      expectWithinBudget(minimumTimeBudget) {
        Self.burnCPU(.milliseconds(300))
      }
    } matching: { issue in
      issue.comments.contains { $0.rawValue.contains("over the budget") }
    }
  }

  /// The work of every child task counts, not only the body's own thread:
  /// two children of 150 ms each are 300 ms of work.
  @Test func anAsyncBodyOverTheBudgetRecordsAnIssue() async {
    await withKnownIssue {
      await expectWithinBudget(minimumTimeBudget) {
        await withTaskGroup(of: Void.self) { group in
          for _ in 0..<2 {
            group.addTask { Self.burnCPU(.milliseconds(150)) }
          }
        }
      }
    } matching: { issue in
      issue.comments.contains { $0.rawValue.contains("over the budget") }
    }
  }

  /// ENV-4: on a loaded machine (several agents building at once, load
  /// average over 100) a body waits for a free core, and wall time grew
  /// past budgets with no change in the code. Time spent waiting, for a
  /// core or in a sleep, is not the body's work and must not count.
  @Test func waitingDoesNotCountAgainstTheBudget() {
    expectWithinBudget(minimumTimeBudget) {
      Thread.sleep(forTimeInterval: 0.4)
    }
  }

  @Test func anAsyncBodyThatWaitsDoesNotUseItsBudget() async {
    await expectWithinBudget(minimumTimeBudget) {
      try? await Task.sleep(for: .milliseconds(400))
    }
  }

  /// A slowdown that is a wait (a sleep, a lock, disk, another thread) uses
  /// no CPU time, so the budget cannot see it. The wall clock still stops
  /// it, at a limit far above anything load causes (ENV-4 review, mutation
  /// D: a 2 ms wait per caller took 25 s and passed a CPU budget).
  @Test func aWaitPastTheHangLimitRecordsAnIssue() {
    withKnownIssue {
      expectWork(Work(cpu: .zero, wall: .seconds(11)), within: minimumTimeBudget)
    } matching: { issue in
      issue.comments.contains { $0.rawValue.contains("hang limit") }
    }
  }

  @Test(arguments: [
    (budget: minimumTimeBudget, limit: Duration.seconds(10)),
    (budget: .seconds(5), limit: .seconds(10)),
    (budget: .seconds(10), limit: .seconds(20)),
    (budget: .seconds(60), limit: .seconds(120)),
  ])
  func theHangLimitIsTwiceTheBudgetAndAtLeastTenSeconds(budget: Duration, limit: Duration) {
    #expect(hangLimit(for: budget) == limit)
  }

  @Test func aWaitUnderTheHangLimitRecordsNoIssue() {
    expectWork(Work(cpu: .zero, wall: .seconds(9)), within: minimumTimeBudget)
  }

  /// Uses `work` of CPU time on the calling thread, however long a loaded
  /// machine makes that take on the wall clock.
  static func burnCPU(_ work: Duration) {
    let end = threadCPUTime() + work
    var spin: UInt64 = 0
    while threadCPUTime() < end { spin &+= 1 }
    #expect(spin > 0)
  }

  /// Swift Testing runs tests on Swift's shared pool of threads, one thread
  /// per core. CPU-heavy sync tests can hold all of them for seconds, and
  /// an async body that suspends then waits for a free thread: a 300 ms
  /// sleep was measured at 12 s. That is queueing, not the body's work, so
  /// the helper runs async bodies on a thread of their own. This test fills
  /// the pool for over a second and expects a short async body to stay fast.
  @Test func anAsyncBodyIsNotSlowedByABusyThreadPool() async {
    let priority = Task.currentPriority
    for _ in 0..<(2 * ProcessInfo.processInfo.activeProcessorCount) {
      Task.detached(priority: priority) { Self.holdThisThread(seconds: 0.75) }
    }
    await expectWithinBudget(.milliseconds(500)) {
      await withTaskGroup(of: Void.self) { group in
        for _ in 0..<100 {
          group.addTask { await Task.yield() }
        }
      }
    }
  }

  /// Blocks the calling thread, as a CPU-heavy sync test does.
  static func holdThisThread(seconds: Double) {
    Thread.sleep(forTimeInterval: seconds)
  }

  /// A budget close to the body's real time fails on load noise, not on a
  /// real slowdown. The floor makes such a budget fail on every run, so it
  /// is fixed when it is written and not on a busy night.
  @Test func aBudgetUnderTheFloorRecordsAnIssue() {
    withKnownIssue {
      expectWithinBudget(minimumTimeBudget - .milliseconds(1)) {}
    } matching: { issue in
      issue.comments.contains { $0.rawValue.contains("under the floor") }
    }
  }

  @Test func aBudgetAtTheFloorIsAllowed() {
    expectWithinBudget(minimumTimeBudget) {}
  }

  @Test func errorFromTheBodyPassesThrough() {
    struct Boom: Error {}
    #expect(throws: Boom.self) {
      try expectWithinBudget(.seconds(5)) { throw Boom() }
    }
  }
}
