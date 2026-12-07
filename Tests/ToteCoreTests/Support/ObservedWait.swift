import Foundation
import Observation

/// Waits until `condition` holds (ENV-8). Observation wakes it when a value
/// the condition reads changes: no clock, no poll and no yield loop, so a
/// slow, loaded machine only makes it later, never wrong. A cancelled task
/// (the suite's `.timeLimit`, the hang limit of AGENTS.md ENV-4) ends the
/// wait, so a condition that never comes true fails the test instead of
/// hanging the run.
@MainActor func untilObserved(_ condition: @escaping @MainActor () -> Bool) async {
  while !condition(), !Task.isCancelled {
    let changed = CountSignal()
    withObservationTracking {
      _ = condition()
    } onChange: {
      changed.add()
    }
    // The value may have changed between the check and the tracking.
    if condition() { return }
    await changed.wait(until: 1)
  }
}
