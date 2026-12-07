import Foundation
import Testing
import os

@testable import ToteCore

/// The gate lets one Vision read run at a time in the helper. Two reads at
/// once while the text model loads failed with an `e5rtError` (S14), and
/// text capture (S15) will read while the OCR worker reads.
@Suite(.timeLimit(.minutes(1))) struct VisionGateTests {
  /// Who is inside the gate, and the most ever inside at once.
  final class Occupancy: Sendable {
    private let state = OSAllocatedUnfairLock(initialState: (inside: 0, most: 0, log: [String]()))

    func enter(_ name: String) {
      state.withLock {
        $0.inside += 1
        $0.most = max($0.most, $0.inside)
        $0.log.append("\(name) in")
      }
    }

    func leave(_ name: String) {
      state.withLock {
        $0.inside -= 1
        $0.log.append("\(name) out")
      }
    }

    var most: Int { state.withLock { $0.most } }
    var log: [String] { state.withLock { $0.log } }
  }

  @Test func twoConcurrentCallersNeverOverlap() async throws {
    let queued = Signal()
    let gate = VisionGate(didQueue: { queued.fire() })
    let occupancy = Occupancy()
    let firstInside = Signal()
    let releaseFirst = Signal()

    let first = Task {
      try await gate.run {
        occupancy.enter("first")
        firstInside.fire()
        await releaseFirst.wait()
        occupancy.leave("first")
      }
    }
    await firstInside.wait()
    let second = Task {
      try await gate.run {
        occupancy.enter("second")
        occupancy.leave("second")
      }
    }
    await queued.wait()
    // The second caller is waiting at the gate and has not started.
    #expect(occupancy.log == ["first in"])

    releaseFirst.fire()
    try await first.value
    try await second.value

    #expect(occupancy.most == 1)
    #expect(occupancy.log == ["first in", "first out", "second in", "second out"])
  }

  @Test func manyCallersRunOneAtATimeAndAllRun() async throws {
    let gate = VisionGate()
    let occupancy = Occupancy()

    try await withThrowingTaskGroup(of: Void.self) { group in
      for index in 0..<200 {
        group.addTask {
          try await gate.run {
            occupancy.enter("\(index)")
            await Task.yield()
            occupancy.leave("\(index)")
          }
        }
      }
      try await group.waitForAll()
    }

    #expect(occupancy.most == 1)
    #expect(occupancy.log.count == 400)
  }

  @Test func aCancelledWaiterLeavesTheQueueAndNeverRuns() async throws {
    let queued = Signal()
    let gate = VisionGate(didQueue: { queued.fire() })
    let firstInside = Signal()
    let releaseFirst = Signal()
    let ran = OSAllocatedUnfairLock(initialState: false)

    let first = Task {
      try await gate.run {
        firstInside.fire()
        await releaseFirst.wait()
      }
    }
    await firstInside.wait()
    let waiter = Task { try await gate.run { ran.withLock { $0 = true } } }
    await queued.wait()
    waiter.cancel()

    await #expect(throws: CancellationError.self) { try await waiter.value }
    releaseFirst.fire()
    try await first.value
    // The gate is free again: a new caller runs at once.
    let after = try await gate.run { "after" }

    #expect(after == "after")
    #expect(ran.withLock { $0 } == false)
  }

  /// Cancelled after it got its place number but before it joined the
  /// queue: it must leave at once, not wait its whole turn (review round 1).
  /// If it joins the queue anyway (the bug), the queue hook frees the gate,
  /// so the test ends and fails instead of hanging.
  @Test func aCallerCancelledBeforeItJoinsTheQueueLeavesAtOnce() async throws {
    let releaseGate = Signal()
    let joinedQueue = OSAllocatedUnfairLock(initialState: false)
    let gate = VisionGate(
      didIssue: { withUnsafeCurrentTask { $0?.cancel() } },
      didQueue: {
        joinedQueue.withLock { $0 = true }
        releaseGate.fire()
      })
    let holding = Signal()
    let holder = Task {
      try await gate.run {
        holding.fire()
        await releaseGate.wait()
      }
    }
    await holding.wait()
    let ran = OSAllocatedUnfairLock(initialState: false)

    let caller = Task { try await gate.run { ran.withLock { $0 = true } } }

    await #expect(throws: CancellationError.self) { try await caller.value }
    #expect(joinedQueue.withLock { $0 } == false)
    #expect(ran.withLock { $0 } == false)
    releaseGate.fire()
    try await holder.value
    // The gate is free again. (A caller that finds it free gets no place
    // number, so the hook does not run.)
    let next = try await gate.run { 1 }
    #expect(next == 1)
  }

  @Test func aBodyThatThrowsFreesTheGate() async throws {
    struct Broken: Error {}
    let gate = VisionGate()

    await #expect(throws: Broken.self) { try await gate.run { throw Broken() } }
    let next = try await gate.run { 42 }

    #expect(next == 42)
  }

  @Test func anAlreadyCancelledCallerDoesNotRun() async throws {
    let gate = VisionGate()
    let ran = OSAllocatedUnfairLock(initialState: false)
    let task = Task {
      withUnsafeCurrentTask { $0?.cancel() }
      try await gate.run { ran.withLock { $0 = true } }
    }

    await #expect(throws: CancellationError.self) { try await task.value }
    #expect(ran.withLock { $0 } == false)
  }

  /// ENV-1 worst case: a long queue (text capture pressed again and again
  /// while many images wait) must not cost more than linear time.
  ///
  /// The budget runs the callers one at a time on one thread, so a body
  /// that never suspends ends before the next caller starts and no queue
  /// forms (ENV-4 found this). Each body yields, so the other callers find
  /// the gate busy and queue; the queued count proves the queue was long.
  @Test func tenThousandQueuedCallersRunWithinBudget() async throws {
    let queued = OSAllocatedUnfairLock(initialState: 0)
    let gate = VisionGate(didQueue: { queued.withLock { $0 += 1 } })
    let count = OSAllocatedUnfairLock(initialState: 0)

    try await expectWithinBudget(.seconds(10)) {
      try await withThrowingTaskGroup(of: Void.self) { group in
        for _ in 0..<10_000 {
          group.addTask {
            try await gate.run {
              await Task.yield()
              count.withLock { $0 += 1 }
            }
          }
        }
        try await group.waitForAll()
      }
    }

    #expect(count.withLock { $0 } == 10_000)
    #expect(queued.withLock { $0 } >= 9_000)
  }
}
