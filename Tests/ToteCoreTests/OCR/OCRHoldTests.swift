import Foundation
import Testing
import os

@testable import ToteCore

/// R14c rule A (user decision, FINAL): background OCR reads only while the
/// notch is closed. With the expanded view open, OCR of text-heavy
/// screenshots peaked at about 308 MB, over the 250 MB cap; the two never
/// run together now. A read already running when the notch opens finishes
/// and is stored; the drain then waits and goes on when the notch closes.
/// A user's text capture never waits for this. Count waits only (ENV-8).
@Suite(.timeLimit(.minutes(1))) struct OCRHoldTests {
  let clock = ManualClock()
  let blobs = FakeBlobStore()

  private func store(images: Int) throws -> (ClipStore, [Clip.ID]) {
    let store = try StoreFixtures.inMemoryStore(clock: clock, blobs: blobs)
    var ids: [Clip.ID] = []
    for index in 0..<images {
      clock.advance(seconds: 1)
      ids.append(
        try store.insert(
          NewClip(
            items: [[.init(type: .init("public.png"), data: Data([UInt8(index), 9, 9]))]],
            kind: .image, text: nil, sourceApp: nil)
        ).clip.id)
    }
    return (store, ids)
  }

  /// The drain's result, or `nil` when the test is cancelled first (its
  /// time limit). The drain is cancelled then too, but a broken hold can
  /// lose its waiter for good, so the test stops waiting either way: it
  /// fails instead of hanging (ENV-4, ENV-8).
  static func result(of drain: Task<Int, Never>) async -> Int? {
    let answer = OnceResult()
    return await withTaskCancellationHandler {
      await withCheckedContinuation { continuation in
        answer.set(continuation)
        Task { answer.give(await drain.value) }
      }
    } onCancel: {
      drain.cancel()
      answer.give(nil)
    }
  }

  /// Resumes its continuation once, with the first answer given.
  final class OnceResult: Sendable {
    private struct State {
      var continuation: CheckedContinuation<Int?, Never>?
      var answer: Int??
    }
    private let state = OSAllocatedUnfairLock(initialState: State())

    func set(_ continuation: CheckedContinuation<Int?, Never>) {
      let ready = state.withLock { state -> Int?? in
        if let answer = state.answer { return answer }
        state.continuation = continuation
        return nil
      }
      if let ready { continuation.resume(returning: ready) }
    }

    func give(_ value: Int?) {
      let waiting = state.withLock { state -> CheckedContinuation<Int?, Never>? in
        guard state.answer == nil else { return nil }
        state.answer = .some(value)
        defer { state.continuation = nil }
        return state.continuation
      }
      waiting?.resume(returning: value)
    }
  }

  private func worker(
    _ store: ClipStore, _ recognizer: any TextRecognizer, hold: OCRHold,
    pacing: OCRPacing = .none, pause: FakePause = FakePause()
  ) -> OCRWorker {
    OCRWorker(
      store: store, recognizer: recognizer, pacing: pacing, hold: hold, pause: pause.wait,
      sleep: neverTimesOut)
  }

  /// Closed: nothing changes, every image is read.
  @Test func whileClosedEveryImageIsRead() async throws {
    let (store, _) = try store(images: 3)
    let hold = OCRHold()
    let recognizer = FakeRecognizer(text: "x")

    #expect(await worker(store, recognizer, hold: hold).drain() == 3)
    #expect(recognizer.images.count == 3)
  }

  /// Open: no read starts. Closed again: the same drain reads them all,
  /// and search finds the text.
  @Test func whileOpenNoReadStartsAndClosingResumes() async throws {
    let (store, _) = try store(images: 2)
    let waiting = CountSignal()
    let hold = OCRHold(didWait: { waiting.add() })
    hold.notchOpened()
    let recognizer = FakeRecognizer(text: "invoice 48213")
    let worker = worker(store, recognizer, hold: hold)

    let drain = Task { await worker.drain() }
    await waiting.wait(until: 1)
    #expect(recognizer.images.isEmpty)
    #expect(try store.nextClipAwaitingOCR() != nil)

    hold.notchClosed()

    #expect(await Self.result(of: drain) == 2)
    #expect(try store.nextClipAwaitingOCR() == nil)
    let found = try store.search(SearchQuery.parse("48213"), limit: 10)
    #expect(found.clips.count == 2)
  }

  /// The notch opens during a read: that read finishes and is stored
  /// (never cancelled, never failed); the next one waits for the close.
  @Test func aReadUnderWayWhenTheNotchOpensFinishesAndIsStored() async throws {
    let (store, ids) = try store(images: 2)
    let waiting = CountSignal()
    let hold = OCRHold(didWait: { waiting.add() })
    let recognizer = FakeRecognizer { _ in
      hold.notchOpened()  // the user opens the notch mid-read
      return "first"
    }
    let worker = worker(store, recognizer, hold: hold)

    let drain = Task { await worker.drain() }
    await waiting.wait(until: 1)
    let newest = try #require(ids.last)
    #expect(try store.clip(id: newest)?.ocrState == .done)
    #expect(try store.clip(id: newest)?.ocrText == "first")
    #expect(recognizer.images.count == 1)
    #expect(recognizer.cancelledReads == 0)

    hold.notchClosed()
    #expect(await Self.result(of: drain) == 2)
  }

  /// Back from waiting for the close, the 2 s gap rule still holds
  /// between two Vision reads.
  @Test func closingResumesWithTheGap() async throws {
    let (store, _) = try store(images: 2)
    let waiting = CountSignal()
    let hold = OCRHold(didWait: { waiting.add() })
    let pause = FakePause()
    let recognizer = FakeRecognizer { _ in
      hold.notchOpened()
      return "x"
    }
    let worker = worker(
      store, recognizer, hold: hold, pacing: OCRPacing(gap: .seconds(2)), pause: pause)

    let drain = Task { await worker.drain() }
    await waiting.wait(until: 1)
    #expect(pause.pauses.isEmpty)
    hold.notchClosed()

    #expect(await Self.result(of: drain) == 2)
    #expect(pause.pauses == [.seconds(2)])
  }

  /// A text capture while the notch is open (and OCR waits) runs at once:
  /// the waiting worker holds no Vision gate.
  @Test func aTextCaptureWhileOpenRunsAtOnce() async throws {
    let (store, _) = try store(images: 1)
    let waiting = CountSignal()
    let hold = OCRHold(didWait: { waiting.add() })
    hold.notchOpened()
    let gate = VisionGate()
    let log = OSAllocatedUnfairLock(initialState: [String]())
    let worker = worker(store, GatedRecognizer(gate: gate, log: log), hold: hold)

    let drain = Task { await worker.drain() }
    await waiting.wait(until: 1)
    try await gate.run { log.withLock { $0.append("capture") } }
    hold.notchClosed()

    #expect(await Self.result(of: drain) == 1)
    #expect(log.withLock { $0 } == ["capture", "ocr"])
  }

  /// A screenshot taken while the worker waits is read first after the
  /// close (newest first, as always): the worker asks the store again.
  @Test func aNewerClipStoredWhileWaitingIsReadFirst() async throws {
    let (store, ids) = try store(images: 1)
    let waiting = CountSignal()
    let hold = OCRHold(didWait: { waiting.add() })
    hold.notchOpened()
    let recognizer = FakeRecognizer(text: "x")
    let worker = worker(store, recognizer, hold: hold)

    let drain = Task { await worker.drain() }
    await waiting.wait(until: 1)
    clock.advance(seconds: 60)
    try store.insert(
      NewClip(
        items: [[.init(type: .init("public.png"), data: Data([77, 9, 9]))]], kind: .image,
        text: nil, sourceApp: nil))
    hold.notchClosed()

    #expect(await Self.result(of: drain) == 2)
    #expect(ids.count == 1)
    // Small images are kept inline, so Vision gets their bytes.
    #expect(recognizer.images == [.data(Data([77, 9, 9])), .data(Data([0, 9, 9]))])
  }

  /// A drain cancelled while it waits for the close ends; the clip stays
  /// waiting for the next drain.
  @Test func aCancelWhileWaitingEndsTheDrain() async throws {
    let (store, _) = try store(images: 1)
    let waiting = CountSignal()
    let hold = OCRHold(didWait: { waiting.add() })
    hold.notchOpened()
    let worker = worker(store, FakeRecognizer(text: "x"), hold: hold)

    let drain = Task { await worker.drain() }
    await waiting.wait(until: 1)
    drain.cancel()

    #expect(await Self.result(of: drain) == 0)
    #expect(try store.nextClipAwaitingOCR() != nil)
  }

  /// Open and close many times: each wait ends at the next close.
  @Test(arguments: [1, 3])
  func everyOpenWaitsForItsClose(opens: Int) async throws {
    let (store, _) = try store(images: opens)
    let waiting = CountSignal()
    let hold = OCRHold(didWait: { waiting.add() })
    let recognizer = FakeRecognizer { _ in
      hold.notchOpened()
      return "x"
    }
    hold.notchOpened()
    let worker = worker(store, recognizer, hold: hold)

    let drain = Task { await worker.drain() }
    for index in 1...opens {
      await waiting.wait(until: index)
      #expect(recognizer.images.count == index - 1)
      hold.notchClosed()
    }
    #expect(await Self.result(of: drain) == opens)
  }

  /// The helper's worker and the shelf share one hold: opening the shelf
  /// opens it, closing closes it.
  @MainActor @Test func theShelfOpensAndClosesTheHold() async {
    let hold = OCRHold()
    let model = ShelfModel(
      source: FakeShelfSource(ShelfModelTests.clips(3)), scheduler: FakeScheduler(),
      now: { ShelfModelTests.now }, calendar: ShelfModelTests.calendar)
    model.ocrHold = hold
    #expect(!hold.isOpen)
    model.opened()
    #expect(hold.isOpen)
    model.closed()
    #expect(!hold.isOpen)
  }

  @Test func theHelpersWorkerWaitsForTheClose() throws {
    let (store, _) = try store(images: 0)
    let hold = OCRHold()
    #expect(OCRWorker.live(store: store, hold: hold).hold === hold)
  }
}
