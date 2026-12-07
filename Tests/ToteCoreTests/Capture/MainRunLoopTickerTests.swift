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

    // Waits up to 2 s for three ticks, giving the main run loop time to run.
    let deadline = ContinuousClock.now + .seconds(2)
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
