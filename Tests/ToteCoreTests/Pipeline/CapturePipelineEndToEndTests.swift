import Foundation
import Testing

@testable import ToteCore

/// A fake pasteboard through the real watcher, rules, detection and an
/// on-disk store in a temp folder: what the helper runs, minus AppKit.
@MainActor @Suite struct CapturePipelineEndToEndTests {
  static let nodeTrace = """
    TypeError: Cannot read properties of undefined (reading 'bar')
        at Object.<anonymous> (/Users/me/app/index.js:3:7)
        at Module._compile (node:internal/modules/cjs/loader:1554:14)
        at Module.load (node:internal/modules/cjs/loader:1289:32)
    """

  @Test func copiesAreStoredSkippedAndTaggedOnDisk() throws {
    let folder = try StoreFixtures.temporaryFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let clock = ManualClock()
    let rig = PipelineRig(store: try ClipStore(dataDir: folder, now: { clock.now }), clock: clock)
    rig.pipeline.apply(rig.settings())

    // Stored: plain text.
    rig.copyText("plain words to keep")
    rig.poll()
    // Skipped: a password manager marks the copy concealed (rule 6).
    clock.advance(seconds: 1)
    rig.copyText("hunter2-password", extra: [(.concealed, Data())])
    rig.poll()
    #expect(rig.lastEvent == .skippedByCapture(.skippedType(.concealed)))
    // Skipped: a key in the text (S4 pattern checks).
    rig.copyText("AKIA" + "IOSFODNN7" + "EXAMPLE")
    rig.poll()
    guard case .skippedByRules(.sensitiveContent) = rig.lastEvent else {
      Issue.record("an API key was not skipped as sensitive")
      return
    }
    // Skipped: paused, and nothing read.
    rig.pipeline.apply(rig.settings { $0.paused = true })
    let readsBeforePause = rig.pasteboard.contentCalls
    rig.copyText("copied while paused")
    rig.poll()
    #expect(rig.lastEvent == .skippedByCapture(.paused))
    #expect(rig.pasteboard.contentCalls == readsBeforePause)
    // Stored with tags: a stack trace, after resume.
    rig.pipeline.apply(rig.settings())
    clock.advance(seconds: 1)
    rig.copyText(Self.nodeTrace)
    rig.poll()
    // Stored: an image, large enough to be a blob file.
    clock.advance(seconds: 1)
    rig.pasteboard.copy([(.png, Data(repeating: 0xAB, count: ClipStore.inlineLimit + 1))])
    rig.poll()

    // Read back from a second store on the same folder: it is on disk.
    let reopened = try ClipStore(dataDir: folder, now: { clock.now })
    let clips = try reopened.recentClips(limit: 10)
    #expect(clips.map(\.kind) == [.image, .text, .text])
    #expect(clips.map(\.text) == [nil, Self.nodeTrace, "plain words to keep"])
    #expect(try reopened.tags(of: clips[1].id) == [.error, .stackTrace])
    #expect(try reopened.tags(of: clips[2].id) == [])
    let image = try reopened.representations(clipID: clips[0].id)
    guard case .blob(_, let url) = try #require(image.first).content else {
      Issue.record("the image was not stored as a blob file")
      return
    }
    #expect(FileManager.default.fileExists(atPath: url.path))
    // Only the PNG has a blob file: no skipped copy wrote one (rules and the
    // watcher run before the store).
    let blobs = try FileManager.default.contentsOfDirectory(
      atPath: folder.appendingPathComponent("blobs").path)
    #expect(blobs == [url.lastPathComponent])
    #expect(url.path.hasPrefix(folder.path))
    #expect(rig.pipeline.status(permissions: Self.noPermissions).clipCount == 3)
  }

  static let noPermissions = ToteProtocol.Permissions(
    accessibility: .notGranted, screenRecording: .notGranted)
}
