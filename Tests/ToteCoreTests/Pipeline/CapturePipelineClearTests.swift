import Foundation
import Testing
import os

@testable import ToteCore

/// Clear history in the pipeline (audit finding 1): the delete runs on the
/// pipeline's worker, one job after any copy still being stored, and the
/// count and shelf follow it.
@MainActor @Suite struct CapturePipelineClearTests {
  @Test func clearingRunsOnTheWorkerThenUpdatesTheCount() throws {
    let worker = HeldWorker()
    let rig = try PipelineRig.inMemory(worker: worker)
    rig.pipeline.apply(rig.settings())
    worker.runAll()
    rig.copyText("one")
    rig.poll()
    worker.runAll()
    #expect(rig.pipeline.clipCount == 1)
    let changes = rig.changes
    let extraRan = OSAllocatedUnfairLock(initialState: false)
    var answer: Int??

    rig.pipeline.clearHistory(
      also: { extraRan.withLock { $0 = true } }, then: { answer = .some($0) })
    #expect(worker.count == 1)
    #expect(answer == nil)
    worker.runAll()

    #expect(answer == .some(1))
    #expect(extraRan.withLock { $0 })
    #expect(rig.pipeline.clipCount == 0)
    #expect(rig.changes == changes + 1)
    #expect(rig.lastEvent == .cleared(deleted: 1))
  }
}
