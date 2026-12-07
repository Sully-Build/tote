@testable import ToteCore

/// Reads through `recognizer`, with one more try for an error that may pass
/// (ENV-2). The same rule as `OCRWorker`: `unreadableImage` and
/// cancellation are never tried again, and a second failure throws.
///
/// The failure it prevents: real Vision fails now and then with an
/// `e5rtError` while its text model loads, when other processes (other
/// worktrees' test runs) load it at the same time. The `VisionGate` only
/// serializes reads inside one process. Without this, the gate failed in 2
/// of 4 runs under parallel load; with it, a broken read still fails twice
/// and fails the test.
func readWithOneRetry(_ recognizer: any TextRecognizer, _ image: OCRImage) async throws
  -> String
{
  do {
    return try await recognizer.recognizeText(in: image)
  } catch let error as TextRecognitionError {
    throw error
  } catch let error as CancellationError {
    throw error
  } catch {
    return try await recognizer.recognizeText(in: image)
  }
}
