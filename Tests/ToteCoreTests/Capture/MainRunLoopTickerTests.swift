import Foundation
import Testing

@testable import ToteCore

/// The real ticker, with a short interval. No pasteboard is involved.
@MainActor @Suite(.timeLimit(.minutes(1))) struct MainRunLoopTickerTests {
  @Test func ticksOnTheMainThreadUntilCancelled() async {
    let ticker = MainRunLoopTicker()
    var ticks = 0
    var onMainThread = true
    let ticked = CountSignal()
    let handle = ticker.every(.milliseconds(10)) {
      ticks += 1
      onMainThread = onMainThread && Thread.isMainThread
      ticked.add()
    }

    // Waits for three ticks on a count, with no clock (ENV-8): under load
    // the main thread can wait seconds for a core, and a 2 s limit failed
    // once. The suite's time limit is the hang limit for a ticker that
    // never ticks; a pass takes about 30 ms.
    await ticked.wait(until: 3)
    handle.cancel()
    let ticksAtCancel = ticks
    try? await Task.sleep(for: .milliseconds(60))

    #expect(ticksAtCancel >= 3)
    #expect(onMainThread)
    #expect(ticks == ticksAtCancel)
  }
}
