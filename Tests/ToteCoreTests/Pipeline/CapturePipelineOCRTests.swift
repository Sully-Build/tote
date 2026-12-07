import Darwin
import Foundation
import Testing
import os

@testable import ToteCore

/// New image clips get OCR in the background (W2, S14's "Adapter for W1"
/// steps 1 and 2), so search finds the text in them.
@MainActor @Suite(.timeLimit(.minutes(1))) struct CapturePipelineOCRTests {
  /// Clips left waiting by a restart or a crash, and images stored before
  /// OCR existed (migration v2), are read without waiting for a new copy.
  @Test func aDrainIsAskedForAtLaunch() throws {
    let ocr = CountingOCRQueue()
    _ = try PipelineRig.inMemory(ocr: ocr)

    #expect(ocr.drains == 1)
  }

  @Test func aNewImageCopyAsksForADrain() throws {
    let ocr = CountingOCRQueue()
    let rig = try PipelineRig.inMemory(ocr: ocr)
    rig.pipeline.apply(rig.settings())

    rig.copyImage()
    rig.poll()

    #expect(try rig.store.recentClips(limit: 1).first?.kind == .image)
    #expect(ocr.drains == 2)
  }

  @Test func aTextCopyAsksForNoDrain() throws {
    let ocr = CountingOCRQueue()
    let rig = try PipelineRig.inMemory(ocr: ocr)
    rig.pipeline.apply(rig.settings())

    rig.copyText("plain")
    rig.poll()

    #expect(ocr.drains == 1)
  }

  /// A repeat copy keeps its first OCR state (S14), so an image already
  /// read is not read again.
  @Test func aRepeatCopyOfAnImageAlreadyReadAsksForNoDrain() throws {
    let ocr = CountingOCRQueue()
    let rig = try PipelineRig.inMemory(ocr: ocr)
    rig.pipeline.apply(rig.settings())
    rig.copyImage()
    rig.poll()
    let id = try #require(try rig.store.recentClips(limit: 1).first?.id)
    try rig.store.recordOCR(.read("text"), clipID: id)

    rig.copyText("between")
    rig.poll()
    rig.copyImage()
    rig.poll()

    #expect(ocr.drains == 2)
  }

  @Test func anImageSkippedWhilePausedAsksForNoDrain() throws {
    let ocr = CountingOCRQueue()
    let rig = try PipelineRig.inMemory(ocr: ocr)
    rig.pipeline.apply(rig.settings { $0.paused = true })

    rig.copyImage()
    rig.poll()

    #expect(ocr.drains == 1)
  }

  /// The real queue and worker with a fake recognizer: the copy's text is
  /// stored, and the read ran off the main thread.
  @Test func aCopiedImageIsReadOffTheMainThreadAndItsTextStored() async throws {
    let clock = ManualClock()
    let store = try StoreFixtures.inMemoryStore(clock: clock)
    let onMain = OSAllocatedUnfairLock<[Bool]>(initialState: [])
    let recognizer = FakeRecognizer { _ in
      let onMainThread = pthread_main_np() != 0
      onMain.withLock { $0.append(onMainThread) }
      return "Invoice 48213"
    }
    let ocr = BackgroundOCR(worker: OCRWorker(store: store, recognizer: recognizer))
    let rig = PipelineRig(store: store, clock: clock, ocr: ocr)
    rig.pipeline.apply(rig.settings())

    rig.copyImage()
    rig.poll()
    await ocr.waitUntilIdle()

    let clip = try #require(try store.recentClips(limit: 1).first)
    #expect(clip.ocrText == "Invoice 48213")
    #expect(clip.ocrState == .done)
    #expect(onMain.withLock { $0 } == [false])
    #expect(try store.search(.parse("48213"), limit: 10).clips.map(\.id) == [clip.id])
  }
}
