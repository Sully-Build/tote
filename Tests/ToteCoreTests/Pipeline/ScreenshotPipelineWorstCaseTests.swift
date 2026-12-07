import Foundation
import Testing

@testable import ToteCore

/// Worst-case inputs for screenshot history (AGENTS.md, Testing rules; W2).
/// The failure these catch: a step that grows faster than its input (a
/// second copy of the bytes, a per-clip scan for each screenshot) is fine on
/// one small file and stalls the worker on a 6K screenshot or a burst.
/// Budgets are about 10 times the debug time in a full `swift test` run.
@MainActor @Suite struct ScreenshotPipelineWorstCaseTests {
  /// A 6K display at 2x as an uncompressed-looking PNG is tens of MB. No
  /// size limit set (the host may set none). Measured: about 0.5 s (debug,
  /// on-disk store in a temp folder).
  @Test func aFiftyMegabyteScreenshotIsStoredInTime() throws {
    let folder = try StoreFixtures.temporaryFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let store = try ClipStore(dataDir: folder)
    let files = FakeScreenshotFiles()
    let url = URL(fileURLWithPath: "/Users/test/Desktop/Screenshot big.png")
    let bytes = Data(repeating: 0xA5, count: 50 * 1_000_000)
    files.set(url.path, bytes)

    let processed = expectWithinBudget(.seconds(5)) {
      CapturePipeline.processScreenshot(
        url, type: .png, rules: CaptureRules(), files: files, store: store, isOn: { true })
    }
    let outcome = try #require(processed)

    guard case .stored(let id, isNew: true) = outcome.event else {
      Issue.record("not stored: \(outcome.event)")
      return
    }
    #expect(outcome.imageAwaitsOCR)
    #expect(try store.clip(id: id)?.isScreenshot == true)
  }

  /// One rescan (FSEvents dropped events) can report many screenshots at
  /// once. 2,000 found together, each stored. Measured: about 0.4 s alone,
  /// up to 1.2 s in a full `swift test` run on a loaded machine.
  @Test func twoThousandScreenshotsFoundAtOnceAreAllStoredInTime() throws {
    let rig = try PipelineRig.inMemory(screenshots: true)
    rig.pipeline.apply(rig.settings { $0.screenshotHistory = true })
    for index in 0..<2_000 {
      let path = PipelineRig.desktop + "/Screenshot \(index).png"
      rig.shotFolders.add(path, createdAt: PipelineRig.shotStart.addingTimeInterval(5))
      rig.shotFiles.set(path, Data("image \(index)".utf8))
    }

    expectWithinBudget(.seconds(10)) {
      rig.shotEvents.send([.rescan])
    }

    #expect(try rig.store.clipCount() == 2_000)
    #expect(rig.pipeline.clipCount == 2_000)
  }
}
