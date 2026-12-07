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
  /// The clip is in the history (new, or an older one moved to the top)
  /// and on the clipboard.
  case stored(Clip.ID)
  /// The clip is in the history, but the clipboard write failed (R10). The
  /// clipboard may be empty.
  case storedNotCopied(Clip.ID)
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
    let message: String
    switch self {
    case .failed(.capture): message = "tool: could not capture the screen area"
    case .failed(.textRecognition): message = "tool: could not read text in the screen area"
    case .failed(.store): message = "tool: could not store the clip"
    case .storedNotCopied: message = "tool: could not write the clipboard"
    default: return nil
    }
    return ToteProtocol.ErrorEventMessage(code: .internal, message: message)
  }

  /// Whether the shelf opens again after a tool that closed it: when there
  /// is something to see in it, the new clip or a message (R10,
  /// `ShelfToolMessage`). A cancel stays quiet: the user chose it. The
  /// permission paths bring macOS's prompt or System Settings to the
  /// front, and the shelf would sit over them.
  public var reopensShelf: Bool {
    switch self {
    case .stored, .storedNotCopied, .notReady, .skipped, .noText, .failed: true
    case .cancelled, .busy, .askedForScreenRecording, .openedScreenRecordingSettings: false
    }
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
/// clip was stored, so the user sees the new clip, newest and selected, or
/// when the helper has a message to show there (R10: no text, a refusal,
/// a failure).
///
/// A stored result is also copied to the clipboard (R10, user decision
/// Q14), so ⌘V pastes it at once. The write is Tote's own (S8's marker), so
/// the watcher does not store it a second time. Nothing kept, nothing
/// copied: the copy comes only after the store took the clip, so a rule
/// that refuses it (pause included) leaves the clipboard as it was.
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
  private let pasteboard: any PasteboardWriter
  private let closeShelf: @MainActor () -> Void
  private let showShelf: @MainActor () -> Void
  /// The selection time limit's wait. `nil` = `Task.sleep`. Optional, not
  /// a default closure: W2 found that a cancelled `Task.sleep` inside a
  /// default-argument closure crashed debug builds.
  private let sleep: (@Sendable (Duration) async throws -> Void)?

  /// - `pasteboard`: the general pasteboard, written as Tote's own.
  /// - `closeShelf`: closes the open notch.
  /// - `showShelf`: opens the shelf again on the new clip.
  /// - `sleep`: tests run the selection time limit out by hand.
  public init(
    sink: any ToolClipSink, frontmost: any FrontmostAppSource, clock: any CaptureClock,
    colorSampler: any ColorSampler, screenRecording: any ScreenRecordingAccess,
    askLedger: any ScreenRecordingAskLedger, areaCapture: any ScreenAreaCapture,
    pasteboard: any PasteboardWriter, recognizer: any TextRecognizer = VisionTextRecognizer(),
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
    self.pasteboard = pasteboard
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
    return reopen(await store(ToolClip.color(color, sourceApp: sourceApp, at: clock.now())))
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
    return reopen(await selectAndRead(from: sourceApp))
  }

  /// Text capture once the shelf is closed: the selection, the read, the
  /// store.
  private func selectAndRead(from sourceApp: SourceApp?) async -> ToolOutcome {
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

  /// Stores the clip, then copies it. The copy is the tool clip itself:
  /// one plain-text item, the colour's hex or the captured text.
  private func store(_ copy: CapturedCopy) async -> ToolOutcome {
    let outcome = await sink.storeToolClip(copy)
    guard case .stored(let id) = outcome else { return outcome }
    return pasteboard.writeOwn(copy.items) ? outcome : .storedNotCopied(id)
  }

  /// The end of a run that closed the shelf.
  private func reopen(_ outcome: ToolOutcome) -> ToolOutcome {
    if outcome.reopensShelf { showShelf() }
    return outcome
  }
}
