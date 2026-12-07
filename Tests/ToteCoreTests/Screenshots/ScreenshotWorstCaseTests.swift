import Foundation
import Testing

@testable import ToteCore

/// A Desktop with tens of thousands of files: a rescan checks each one once
/// and stays linear (AGENTS.md, Testing rules). Measured: about 0.13 s in a
/// full `swift test` run, up to 0.37 s on a loaded machine.
@MainActor @Suite struct ScreenshotWorstCaseTests {
  @Test func aRescanOfAHugeFolderIsFast() {
    let desktop = "/Users/test/Desktop"
    let start = Date(timeIntervalSince1970: 1_800_000_000)
    let fileSystem = FakeFileSystem()
    let events = FakeFolderEvents()
    let sink = RecordingScreenshotSink()
    let watcher = ScreenshotWatcher(
      fileSystem: fileSystem, events: events, sink: sink, worker: ImmediateWorker(),
      now: { start })
    watcher.start(in: URL(fileURLWithPath: desktop, isDirectory: true))
    for index in 0..<20_000 {
      fileSystem.add(
        "\(desktop)/file \(index).png", createdAt: start.addingTimeInterval(1),
        marked: index.isMultiple(of: 10))
    }

    expectWithinBudget(.seconds(3)) {
      events.send([.rescan])
      events.send([.rescan])
    }

    #expect(sink.found.count == 2_000)
  }
}
