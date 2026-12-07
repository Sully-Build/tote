import Foundation
import Vision

/// OCR with Vision's `VNRecognizeTextRequest`, on device (DESIGN.md section
/// 2). It reads an image file or image bytes only, never the screen, so it
/// needs no permission.
public struct VisionTextRecognizer: TextRecognizer {
  /// Test hook: runs just before Vision starts, so a test can cancel the
  /// task while the read is under way.
  let beforePerform: (@Sendable () -> Void)?

  public init() { beforePerform = nil }

  init(beforePerform: @escaping @Sendable () -> Void) { self.beforePerform = beforePerform }

  /// Runs off the caller's actor: a full-screen screenshot can take a second
  /// or more, and on the main actor that would freeze the notch.
  ///
  /// `perform` blocks the thread it runs on until Vision is done. The OCR
  /// worker reads one image at a time, so this holds at most one thread.
  @concurrent
  public func recognizeText(in image: OCRImage) async throws -> String {
    try Task.checkCancellation()
    let request = VNRecognizeTextRequest()
    request.recognitionLevel = .accurate
    request.usesLanguageCorrection = true
    // Screenshots hold any language; a fixed list would drop Japanese text
    // from search.
    request.automaticallyDetectsLanguage = true

    let handler =
      switch image {
      case .data(let data): VNImageRequestHandler(data: data)
      case .file(let url): VNImageRequestHandler(url: url)
      }

    let cancel = CancelBox(request)
    try await withTaskCancellationHandler {
      beforePerform?()
      try handler.perform([request])
    } onCancel: {
      cancel.cancel()
    }
    // A request cancelled mid-read can end without an error and with part of
    // the text; that text must not be stored as the full result.
    try Task.checkCancellation()

    let lines = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
    return lines.joined(separator: "\n")
  }
}

/// Lets the cancellation handler, which may run on another thread, stop the
/// Vision request. `VNRequest.cancel()` is safe to call from any thread;
/// nothing else of the request is touched through this box.
private final class CancelBox: @unchecked Sendable {
  private let request: VNRequest

  init(_ request: VNRequest) { self.request = request }

  func cancel() { request.cancel() }
}
