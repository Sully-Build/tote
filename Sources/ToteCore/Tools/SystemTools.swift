import AppKit
import CoreGraphics

// The real adapters for the shelf tools. Each one touches the screen or a
// permission, so no test runs them (AGENTS.md rule 2); the S15 manual
// checklist covers them. Every decision is in `ShelfTools`.

extension PickedColor {
  /// The sampled colour in sRGB, as hex on the web means it. `nil` for a
  /// colour with no sRGB parts (a pattern), which the sampler never gives.
  public init?(nsColor: NSColor) {
    guard let srgb = nsColor.usingColorSpace(.sRGB) else { return nil }
    self.init(
      red: Double(srgb.redComponent), green: Double(srgb.greenComponent),
      blue: Double(srgb.blueComponent), alpha: Double(srgb.alphaComponent))
  }
}

/// `NSColorSampler`: the system loupe. It needs no permission: macOS shows
/// it and hands back only the one colour the user clicked.
@MainActor public final class SystemColorSampler: ColorSampler {
  /// Kept while the loupe is up (and until the next pick), so AppKit's
  /// sampler is not freed under the user's cursor.
  private var sampler: NSColorSampler?

  public init() {}

  public func pickColor() async -> PickedColor? {
    let sampler = NSColorSampler()
    self.sampler = sampler
    return await withCheckedContinuation { continuation in
      sampler.show { color in
        continuation.resume(returning: color.flatMap(PickedColor.init(nsColor:)))
      }
    }
  }
}

/// Screen Recording through CoreGraphics. `CGPreflightScreenCaptureAccess`
/// never prompts; `CGRequestScreenCaptureAccess` shows the macOS prompt
/// the first time only.
@MainActor public final class SystemScreenRecordingAccess: ScreenRecordingAccess {
  static let settingsURL = URL(
    string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture")!

  public init() {}

  public var isGranted: Bool { CGPreflightScreenCaptureAccess() }

  public func request() { _ = CGRequestScreenCaptureAccess() }

  public func openSettings() { NSWorkspace.shared.open(Self.settingsURL) }
}

/// Area selection and capture with macOS's own tool, `screencapture -i`:
/// the crosshair the user knows from Cmd+Shift+4 (Space for a window, Esc
/// to cancel), on every screen, with no window of Tote's own that could
/// take focus. The PNG goes to a new temp folder that is read and deleted at
/// once, so the picture of the screen is never kept; only its text is.
///
/// A cancel of the calling task (the time limit, or the run cancelled) and
/// `stop()` (the helper is exiting) end the `screencapture` process, so the
/// crosshair never outlives the request. A folder left by a helper that was
/// killed is removed at the next launch (`TextCaptureLeftovers`).
@MainActor public final class SystemScreenAreaCapture: ScreenAreaCapture {
  public static let folderPrefix = TextCaptureLeftovers.prefix
  static let tool = URL(fileURLWithPath: "/usr/sbin/screencapture")

  private let temporaryFolder: URL
  private var running: ScreenCaptureRun?

  public init(temporaryFolder: URL = FileManager.default.temporaryDirectory) {
    self.temporaryFolder = temporaryFolder
  }

  public func captureArea() async throws -> Data? {
    try Task.checkCancellation()
    let folder = temporaryFolder.appendingPathComponent(
      Self.folderPrefix + UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let file = folder.appendingPathComponent("area.png")

    let process = Process()
    process.executableURL = Self.tool
    // -i: the user selects the area; -x: no sound. No -c: never the
    // clipboard.
    process.arguments = ["-i", "-x", file.path]
    let run = ScreenCaptureRun(process)
    running = run
    defer { if running === run { running = nil } }
    try await withTaskCancellationHandler {
      try await run.waitUntilEnded()
    } onCancel: {
      run.stop()
    }
    // A stopped capture may still have written a file; it is not read.
    guard !run.wasStopped, !Task.isCancelled else { return nil }
    // Esc leaves no file.
    guard FileManager.default.fileExists(atPath: file.path) else { return nil }
    return try Data(contentsOf: file)
  }

  /// Ends a selection still on screen. The helper calls it before it exits.
  public func stop() {
    running?.stop()
  }
}

/// One `screencapture` process. `stop()` may come from any thread (a task
/// cancel handler) at any time: before the launch (then it never launches),
/// during it, or after the end. A `Process` must not be terminated before
/// it was launched (that raises an exception), so launch and terminate
/// happen under one lock.
final class ScreenCaptureRun: @unchecked Sendable {
  private let process: Process
  private let lock = NSLock()
  private var launched = false
  private var stopped = false

  init(_ process: Process) { self.process = process }

  var wasStopped: Bool { lock.withLock { stopped } }

  /// Launches the process (unless already stopped) and returns when it has
  /// ended. Throws when it cannot launch.
  func waitUntilEnded() async throws {
    try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
      process.terminationHandler = { _ in continuation.resume() }
      let launch: Result<Bool, Error> = lock.withLock {
        guard !stopped else { return .success(false) }
        do {
          try process.run()
          launched = true
          return .success(true)
        } catch {
          return .failure(error)
        }
      }
      switch launch {
      case .success(true):
        break  // The termination handler resumes.
      case .success(false):
        process.terminationHandler = nil
        continuation.resume()
      case .failure(let error):
        process.terminationHandler = nil
        continuation.resume(throwing: error)
      }
    }
  }

  func stop() {
    lock.withLock {
      stopped = true
      if launched, process.isRunning { process.terminate() }
    }
  }
}
