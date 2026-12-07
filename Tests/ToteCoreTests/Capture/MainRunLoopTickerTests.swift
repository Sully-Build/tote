import Foundation
import Testing

@testable import ToteCore

/// The real ticker, with a short interval. No pasteboard is involved.
@MainActor @Suite struct MainRunLoopTickerTests {
  @Test func ticksOnTheMainThreadUntilCancelled() async {
    let ticker = MainRunLoopTicker()
    var ticks = 0
    var onMainThread = true
    let handle = ticker.every(.milliseconds(10)) {
      ticks += 1
      onMainThread = onMainThread && Thread.isMainThread
    }

    // Waits for three ticks, giving the main run loop time to run. The
    // limit only stops a ticker that never ticks; a pass takes about 30 ms.
    // It is wall time, so it is long: under load (ENV-4, load average over
    // 100) the main thread can wait seconds for a core, and 2 s failed once.
    let deadline = ContinuousClock.now + .seconds(20)
    while ticks < 3, ContinuousClock.now < deadline {
      try? await Task.sleep(for: .milliseconds(10))
    }
    handle.cancel()
    let ticksAtCancel = ticks
    try? await Task.sleep(for: .milliseconds(60))

    #expect(ticksAtCancel >= 3)
    #expect(onMainThread)
    #expect(ticks == ticksAtCancel)
  }
}
