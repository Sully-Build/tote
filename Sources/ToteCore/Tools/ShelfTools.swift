import Foundation

/// Why a tool could not do its job. No content, no error text.
public enum ToolFailure: Equatable, Sendable {
  /// The screen area could not be captured.
  case capture
  /// The text in the captured area could not be read (twice).
  case textRecognition
  /// The store could not write the clip.
  case store
}

/// What one use of a shelf tool came to. Holds ids and rule reasons only,
/// never the colour or the text (AGENTS.md rule 7), so the helper may log it.
public enum ToolOutcome: Equatable, Sendable {
  /// The clip is in the history (new, or an older one moved to the top).
  case stored(Clip.ID)
  /// The user pressed Esc in the loupe or the selection, or the run was
  /// cancelled.
  case cancelled
  /// Another tool is using the screen (loupe or selection open).
  case busy
  /// The host's first settings have not arrived, so the rules are unknown
  /// and nothing is stored yet (W1).
  case notReady
  /// A rule refused the clip (S4): pause, a skipped type, an ignored app,
  /// the size limit or a pattern check.
  case skipped(CopySkipReason)
  /// The selected area held no text.
  case noText
  /// Text capture asked macOS for Screen Recording (its prompt shows).
  case askedForScreenRecording
  /// Text capture opened the Screen Recording settings, because Tote had
  /// asked before and macOS shows its prompt only once.
  case openedScreenRecordingSettings
  case failed(ToolFailure)

  /// What the host hears: failures only, with a fixed text.
  public var errorEvent: ToteProtocol.ErrorEventMessage? {
    guard case .failed(let failure) = self else { return nil }
    let message =
      switch failure {
      case .capture: "tool: could not capture the screen area"
      case .textRecognition: "tool: could not read text in the screen area"
      case .store: "tool: could not store the clip"
      }
    return ToteProtocol.ErrorEventMessage(code: .internal, message: message)
  }
}

/// Where tool clips go. `CapturePipeline` is the production sink, so a tool
/// clip meets the same rules, detection and store as a copy.
@MainActor public protocol ToolClipSink: AnyObject {
  /// `.notReady` or `.skipped(_)` when every text clip from `sourceApp` would
  /// be refused now, before any content exists (pause, a skipped text type,
  /// an ignored app). `nil` when the tool may run.
  func refusal(forToolTextFrom sourceApp: SourceApp?) -> ToolOutcome?
  /// Runs the copy through the rules, detection and the store. Returns
  /// `.stored`, `.skipped`, `.notReady` or `.failed(.store)`.
  func storeToolClip(_ copy: CapturedCopy) async -> ToolOutcome
}

/// The shelf's colour picker and text capture (BUILD_PLAN S15, DESIGN.md
/// decision 13). The shelf sends `.tool(_)`; the helper calls `use(_:)`.
///
/// Both tools close the shelf first (the loupe and the selection need the
/// whole screen, and the shelf covers its top) and open it again when a
/// clip was stored, so the user sees the new clip, newest and selected.
///
/// Text capture needs Screen Recording (DESIGN.md section 6). Without it the
/// tool asks first (decision 15): the macOS prompt the first time, the
/// Screen Recording settings after that, and no capture either way.
///
/// Every OCR read goes through the recognizer, `VisionTextRecognizer` on
/// `VisionGate.shared` unless a test passes its own, so a text capture never
/// runs Vision next to the background OCR worker (decisions.md, W2).
@MainActor public final class ShelfTools {
  /// How long the area selection may stay up. Past it the selection is
  /// cancelled (which ends `screencapture`) and the tools are free again.
  /// The failure it prevents: a selection nobody finishes (the user walked
  /// away, a stuck crosshair) would keep both tools `.busy` until the
  /// helper restarts. Two minutes is far longer than any real selection.
  public static let selectionTimeLimit: Duration = .seconds(120)

  /// `true` while the loupe or the area selection is up. A second tool
  /// then answers `.busy`: two loupes, or a loupe over a selection, would
  /// fight for the same clicks.
  public private(set) var isUsingScreen = false

  let recognizer: any TextRecognizer
  private let sink: any ToolClipSink
  private let frontmost: any FrontmostAppSource
  private let clock: any CaptureClock
  private let colorSampler: any ColorSampler
  private let screenRecording: any ScreenRecordingAccess
  private let askLedger: any ScreenRecordingAskLedger
  private let areaCapture: any ScreenAreaCapture
  private let closeShelf: @MainActor () -> Void
  private let showShelf: @MainActor () -> Void
  /// The selection time limit's wait. `nil` = `Task.sleep`. Optional, not
  /// a default closure: W2 found that a cancelled `Task.sleep` inside a
  /// default-argument closure crashed debug builds.
  private let sleep: (@Sendable (Duration) async throws -> Void)?

  /// - `closeShelf`: closes the open notch.
  /// - `showShelf`: opens the shelf again on the new clip.
  /// - `sleep`: tests run the selection time limit out by hand.
  public init(
    sink: any ToolClipSink, frontmost: any FrontmostAppSource, clock: any CaptureClock,
    colorSampler: any ColorSampler, screenRecording: any ScreenRecordingAccess,
    askLedger: any ScreenRecordingAskLedger, areaCapture: any ScreenAreaCapture,
    recognizer: any TextRecognizer = VisionTextRecognizer(),
    sleep: (@Sendable (Duration) async throws -> Void)? = nil,
    closeShelf: @escaping @MainActor () -> Void, showShelf: @escaping @MainActor () -> Void
  ) {
    self.sleep = sleep
    self.sink = sink
    self.frontmost = frontmost
    self.clock = clock
    self.colorSampler = colorSampler
    self.screenRecording = screenRecording
    self.askLedger = askLedger
    self.areaCapture = areaCapture
    self.recognizer = recognizer
    self.closeShelf = closeShelf
    self.showShelf = showShelf
  }

  /// Runs one tool. `nil` for a tool that is not S15's (quick note is the
  /// host's, expand is S12's).
  /// The helper is exiting: ends a text capture selection still on screen.
  public func stop() {
    areaCapture.stop()
  }

  public func use(_ tool: ShelfTool) async -> ToolOutcome? {
    switch tool {
    case .colorPicker: return await pickColor()
    case .textCapture: return await captureText()
    case .quickNote, .expand: return nil
    }
  }

  private func pickColor() async -> ToolOutcome {
    guard !isUsingScreen else { return .busy }
    // The app the user is looking at, read before the loupe is up.
    let sourceApp = frontmost.frontmostApp
    if let refusal = sink.refusal(forToolTextFrom: sourceApp) { return refusal }
    closeShelf()
    isUsingScreen = true
    let color = await colorSampler.pickColor()
    isUsingScreen = false
    guard let color, !Task.isCancelled else { return .cancelled }
    return await store(ToolClip.color(color, sourceApp: sourceApp, at: clock.now()))
  }

  private func captureText() async -> ToolOutcome {
    guard !isUsingScreen else { return .busy }
    let sourceApp = frontmost.frontmostApp
    // The rules first: they need no permission, and a paused Tote should
    // not show a permission prompt for a clip it would not keep.
    if let refusal = sink.refusal(forToolTextFrom: sourceApp) { return refusal }
    guard screenRecording.isGranted else {
      // The prompt or System Settings comes to the front; the shelf would
      // sit over it.
      closeShelf()
      if askLedger.hasAsked {
        screenRecording.openSettings()
        return .openedScreenRecordingSettings
      }
      askLedger.markAsked()
      screenRecording.request()
      return .askedForScreenRecording
    }
    closeShelf()
    isUsingScreen = true
    let image: Data?
    do {
      image = try await captureWithinTimeLimit()
    } catch is CancellationError {
      isUsingScreen = false
      return .cancelled
    } catch {
      isUsingScreen = false
      return .failed(.capture)
    }
    isUsingScreen = false
    guard let image, !Task.isCancelled else { return .cancelled }

    let text: String
    do {
      text = try await read(image)
    } catch is CancellationError {
      return .cancelled
    } catch {
      return .failed(.textRecognition)
    }
    guard !Task.isCancelled else { return .cancelled }
    guard let copy = ToolClip.text(text, sourceApp: sourceApp, at: clock.now()) else {
      return .noText
    }
    return await store(copy)
  }

  private enum SelectionEnd: Sendable {
    case captured(Data?)
    case timedOut
  }

  /// The selection, raced against `selectionTimeLimit`. The loser is
  /// cancelled: a cancelled selection ends on screen (the
  /// `ScreenAreaCapture` contract), a cancelled wait just stops. A timed-out
  /// selection gives `nil`, as Esc does. A cancel of the whole run cancels
  /// both and throws `CancellationError`.
  private func captureWithinTimeLimit() async throws -> Data? {
    let limit = Self.selectionTimeLimit
    let sleep = self.sleep
    return try await withThrowingTaskGroup(of: SelectionEnd.self) { group in
      group.addTask { .captured(try await self.selectArea()) }
      group.addTask {
        if let sleep {
          try await sleep(limit)
        } else {
          try await Task.sleep(for: limit)
        }
        return .timedOut
      }
      defer { group.cancelAll() }
      try Task.checkCancellation()
      switch try await group.next() {
      case .captured(let image): return image
      case .timedOut, nil: return nil
      }
    }
  }

  /// On the main actor, as the capture seam is.
  private func selectArea() async throws -> Data? {
    try await areaCapture.captureArea()
  }

  /// One more read after a failure that may pass (the first Vision read of
  /// a launch can fail while the model loads; W2). An image Vision can never
  /// read, or a cancel, is not tried again.
  private func read(_ image: Data) async throws -> String {
    do {
      return try await recognizer.recognizeText(in: .data(image))
    } catch let error as TextRecognitionError {
      throw error
    } catch is CancellationError {
      throw CancellationError()
    } catch {
      try Task.checkCancellation()
      return try await recognizer.recognizeText(in: .data(image))
    }
  }

  private func store(_ copy: CapturedCopy) async -> ToolOutcome {
    let outcome = await sink.storeToolClip(copy)
    if case .stored = outcome { showShelf() }
    return outcome
  }
}
