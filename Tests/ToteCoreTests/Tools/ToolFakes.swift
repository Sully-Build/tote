import Foundation
import os

@testable import ToteCore

/// The order things happened in a tool run, across fakes and the notch.
@MainActor final class ToolLog {
  var entries: [String] = []
}

/// NSColorSampler stand-in. Answers at once, or holds until the test
/// finishes the pick (to see what happens while the loupe is up).
@MainActor final class FakeColorSampler: ColorSampler {
  var color: PickedColor?
  var holds = false
  private(set) var shows = 0
  private var waiting: CheckedContinuation<PickedColor?, Never>?
  private let log: ToolLog

  init(log: ToolLog, color: PickedColor? = nil) {
    self.log = log
    self.color = color
  }

  var isShowing: Bool { waiting != nil }

  func pickColor() async -> PickedColor? {
    shows += 1
    log.entries.append("sampler")
    // Only the first pick is held, so a bug that opens a second loupe makes
    // a test fail instead of wait forever.
    guard holds, waiting == nil else { return color }
    return await withCheckedContinuation { waiting = $0 }
  }

  func finish(_ color: PickedColor?) {
    waiting?.resume(returning: color)
    waiting = nil
  }
}

/// Screen Recording stand-in. No test reads or asks for the real one.
@MainActor final class FakeScreenRecording: ScreenRecordingAccess {
  var granted: Bool
  private(set) var requests = 0
  private(set) var settingsOpened = 0
  private let log: ToolLog

  init(log: ToolLog, granted: Bool) {
    self.log = log
    self.granted = granted
  }

  var isGranted: Bool { granted }

  func request() {
    requests += 1
    log.entries.append("request")
  }

  func openSettings() {
    settingsOpened += 1
    log.entries.append("settings")
  }
}

@MainActor final class FakeAskLedger: ScreenRecordingAskLedger {
  var hasAsked: Bool
  init(hasAsked: Bool = false) { self.hasAsked = hasAsked }
  func markAsked() { hasAsked = true }
}

struct FakeCaptureError: Error {}

/// Area selection + capture stand-in. Never touches the real screen.
@MainActor final class FakeAreaCapture: ScreenAreaCapture {
  /// `nil` = the user pressed Esc.
  var result: Result<Data?, FakeCaptureError> = .success(Data([0x89, 0x50, 0x4E, 0x47]))
  /// Throws `CancellationError`, as a capture may when its task is cancelled.
  var cancellationOnCapture = false
  var holds = false
  private(set) var captures = 0
  private var waiting: CheckedContinuation<Data?, Never>?
  private let log: ToolLog

  init(log: ToolLog) { self.log = log }

  /// Times the task of a held selection was cancelled. The contract: a
  /// cancel ends the selection (the real one ends `screencapture`).
  private(set) var cancels = 0
  /// Times the helper ended a selection because it is exiting.
  private(set) var stops = 0

  func stop() {
    stops += 1
    finish(nil)
  }

  var isSelecting: Bool { waiting != nil }

  func captureArea() async throws -> Data? {
    captures += 1
    log.entries.append("capture")
    // Only the first selection is held (see FakeColorSampler).
    if holds, waiting == nil {
      return await withTaskCancellationHandler {
        await withCheckedContinuation { waiting = $0 }
      } onCancel: {
        Task { @MainActor in self.cancelled() }
      }
    }
    if cancellationOnCapture { throw CancellationError() }
    return try result.get()
  }

  func finish(_ data: Data?) {
    waiting?.resume(returning: data)
    waiting = nil
  }

  private func cancelled() {
    cancels += 1
    finish(nil)
  }
}

/// A sink that refuses nothing and records what it would store, for the
/// store-failure path the real pipeline cannot be made to hit.
@MainActor final class FailingToolSink: ToolClipSink {
  private(set) var stores = 0
  func refusal(forToolTextFrom sourceApp: SourceApp?) -> ToolOutcome? { nil }
  func storeToolClip(_ copy: CapturedCopy) async -> ToolOutcome {
    stores += 1
    return .failed(.store)
  }
}

/// The general pasteboard as Tote writes it (`SystemPasteboard.writeOwn`):
/// the items with the own-write marker on each, on the same fake pasteboard
/// the pipeline's watcher reads (R10). Never touches NSPasteboard.
@MainActor final class FakeToolPasteboard: PasteboardWriter {
  let board: FakePasteboard
  private let log: ToolLog
  var succeeds = true
  private(set) var writes: [[CapturedCopy.Item]] = []

  init(board: FakePasteboard, log: ToolLog) {
    self.board = board
    self.log = log
  }

  /// The text of each write, in order.
  var texts: [String] {
    writes.map { items in
      items.flatMap(\.representations).map { String(decoding: $0.data, as: UTF8.self) }.joined()
    }
  }

  func writeOwn(_ items: [CapturedCopy.Item]) -> Bool {
    log.entries.append("copy")
    writes.append(items)
    guard succeeds else { return false }
    board.copy(
      items.map { item in
        item.representations.map { ($0.type, Optional($0.data)) } + [(.toteOwnWrite, Data())]
      })
    return true
  }
}

/// ShelfTools over the real capture pipeline (rules, detection, in-memory
/// store) with every system part faked.
@MainActor final class ToolRig {
  static let picked = PickedColor(red: 224 / 255, green: 122 / 255, blue: 95 / 255)
  static let png = Data([0x89, 0x50, 0x4E, 0x47])

  let log = ToolLog()
  let pipelineRig: PipelineRig
  let sampler: FakeColorSampler
  let screen: FakeScreenRecording
  let ledger: FakeAskLedger
  let area: FakeAreaCapture
  let recognizer: FakeRecognizer
  /// Where the tools copy their result (R10).
  let pasteboard: FakeToolPasteboard
  let tools: ShelfTools

  init(
    granted: Bool = true, asked: Bool = false,
    recognizer: FakeRecognizer = FakeRecognizer(text: "Tote release plan"),
    sink: (any ToolClipSink)? = nil,
    sleep: (@Sendable (Duration) async throws -> Void)? = nil
  ) throws {
    pipelineRig = try PipelineRig.inMemory()
    sampler = FakeColorSampler(log: log, color: Self.picked)
    screen = FakeScreenRecording(log: log, granted: granted)
    ledger = FakeAskLedger(hasAsked: asked)
    area = FakeAreaCapture(log: log)
    self.recognizer = recognizer
    pasteboard = FakeToolPasteboard(board: pipelineRig.pasteboard, log: log)
    let log = self.log
    tools = ShelfTools(
      sink: sink ?? pipelineRig.pipeline, frontmost: pipelineRig.frontmost,
      clock: pipelineRig.captureClock, colorSampler: sampler, screenRecording: screen,
      askLedger: ledger, areaCapture: area, pasteboard: pasteboard, recognizer: recognizer,
      sleep: sleep,
      closeShelf: { log.entries.append("close") }, showShelf: { log.entries.append("show") })
  }

  /// The host's settings, which start capture and set the rules.
  func applySettings(_ change: (inout ToteProtocol.Settings) -> Void = { _ in }) {
    pipelineRig.pipeline.apply(pipelineRig.settings(change))
  }

  var store: ClipStore { pipelineRig.store }

  func clips() throws -> [Clip] { try store.recentClips(limit: 100) }
}

/// A selection time limit the test runs out by hand. Records each limit it
/// was asked to wait and each wait that was cancelled (the selection ended
/// first).
final class FakeSelectionTimer: Sendable {
  private let state = OSAllocatedUnfairLock(initialState: (waits: [Duration](), cancelled: 0))
  private let expired = Signal()

  var waits: [Duration] { state.withLock { $0.waits } }
  var cancelled: Int { state.withLock { $0.cancelled } }
  /// Counts waits that started, for a wait with no clock (ENV-8).
  let started = CountSignal()

  func expire() { expired.fire() }

  @Sendable func sleep(_ duration: Duration) async throws {
    state.withLock { $0.waits.append(duration) }
    started.add()
    await withTaskCancellationHandler {
      await expired.wait()
    } onCancel: {
      expired.fire()
    }
    if Task.isCancelled {
      state.withLock { $0.cancelled += 1 }
      throw CancellationError()
    }
  }
}
