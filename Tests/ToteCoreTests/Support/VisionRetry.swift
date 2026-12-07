import Testing

@testable import ToteCore

/// Reads through `recognizer` for the real Vision tests (ENV-2). Returns
/// the text, or `nil` when Vision's text model was not available to this
/// test process; then the caller skips its checks.
///
/// - `unreadableImage` and cancellation: thrown at once (a real result).
/// - Any other error: one more try after a 1 s pause.
/// - The second try fails with Vision's model error (`CRImageReaderError`
///   `e5rtError`): recorded as an intermittent known issue, `nil` returned.
/// - The second try fails with any other error: thrown, the test fails.
///
/// The failure it prevents: several worktrees run the real Vision tests at
/// once, and the text model is loaded by all of them together. Seen under
/// 4 concurrent runs: the first read in a process waited about 90 s and
/// passed, then every later read in that process failed with `e5rtError`
/// within 10 ms, also after pauses of 1, 2, 4 and 8 s. The `VisionGate`
/// only serializes reads inside one process, and retrying in the same
/// process does not help, so the gate must not fail for it. A wrong text,
/// a wrong error, or an image read as unreadable still fails.
///
/// - Parameter pause: `nil` waits for real (`Task.sleep`). Tests of this
///   helper pass a fake. (Not a default closure: an async default-argument
///   closure crashed debug builds of `OCRWorker`, see W2 notes.)
func readUnlessVisionIsUnavailable(
  _ recognizer: any TextRecognizer, _ image: OCRImage,
  pause: (@Sendable (Duration) async throws -> Void)? = nil
) async throws -> String? {
  do {
    return try await recognizer.recognizeText(in: image)
  } catch let error as TextRecognitionError {
    throw error
  } catch let error as CancellationError {
    throw error
  } catch {
    if let pause {
      try await pause(.seconds(1))
    } else {
      try await Task.sleep(for: .seconds(1))
    }
  }
  do {
    return try await recognizer.recognizeText(in: image)
  } catch {
    guard isVisionModelUnavailable(error) else { throw error }
    withKnownIssue(
      "Vision's text model was not available to this process (ENV-2: other processes loaded it at the same time)",
      isIntermittent: true
    ) { throw error }
    return nil
  }
}

/// Vision's error when its compiled text model cannot be used, as seen
/// under cross-process load: type `CRImageReaderError`, value
/// `e5rtError(...)`. Matched by name: the type is private to Vision.
func isVisionModelUnavailable(_ error: any Error) -> Bool {
  String(describing: type(of: error)) == "CRImageReaderError"
    && String(describing: error).hasPrefix("e5rtError")
}
