import Foundation
import Vision

/// OCR with Vision's `VNRecognizeTextRequest`, on device (DESIGN.md section
/// 2). It reads an image file or image bytes only, never the screen, so it
/// needs no permission.
///
/// Every read goes through a `VisionGate`, `VisionGate.shared` unless a test
/// passes its own, so no two Vision reads in the helper run at once.
public struct VisionTextRecognizer: TextRecognizer {
  let gate: VisionGate
  /// Test hook: runs just before Vision starts, so a test can cancel the
  /// task while the read is under way.
  let beforePerform: (@Sendable () -> Void)?
  /// Test hook: sees the picture handed to Vision (R14b: its pixel count).
  let onPicture: (@Sendable (CGImage) -> Void)?

  public init(gate: VisionGate = .shared) {
    self.gate = gate
    beforePerform = nil
    onPicture = nil
  }

  init(
    gate: VisionGate, beforePerform: (@Sendable () -> Void)? = nil,
    onPicture: (@Sendable (CGImage) -> Void)? = nil
  ) {
    self.gate = gate
    self.beforePerform = beforePerform
    self.onPicture = onPicture
  }

  /// Runs off the caller's actor: a full-screen screenshot can take a second
  /// or more, and on the main actor that would freeze the notch.
  ///
  /// `perform` blocks the thread it runs on until Vision is done. The gate
  /// lets one read run at a time, so this holds at most one thread.
  @concurrent
  public func recognizeText(in image: OCRImage) async throws -> String {
    try await gate.run { try await read(image) }
  }

  private func read(_ image: OCRImage) async throws -> String {
    try Task.checkCancellation()
    let request = VNRecognizeTextRequest()
    request.recognitionLevel = .accurate
    request.usesLanguageCorrection = true
    // Screenshots hold any language; a fixed list would drop Japanese text
    // from search.
    request.automaticallyDetectsLanguage = true

    let cancel = CancelBox(request)
    let lines = try await withTaskCancellationHandler {
      do {
        return try Self.recognize(
          image, with: request, onPicture: onPicture, beforePerform: beforePerform)
      } catch {
        // A cancelled read reports cancellation, whatever Vision threw while
        // it stopped (an `e5rtError` was seen under load), so the caller
        // never counts it as a failed read.
        try Task.checkCancellation()
        let error = error as NSError
        if error.domain == VNErrorDomain && error.code == VNErrorCode.invalidImage.rawValue {
          // Measured on macOS 26: bytes that are not an image, empty bytes
          // and a missing file all give this code at once, before any
          // model runs.
          throw TextRecognitionError.unreadableImage
        }
        throw error
      }
    } onCancel: {
      cancel.cancel()
    }
    // A request cancelled mid-read can end without an error and with part of
    // the text; that text must not be stored as the full result.
    try Task.checkCancellation()
    return lines.joined(separator: "\n")
  }

  /// The blocking part of a read: the picture, Vision, the lines.
  ///
  /// The picture is at most `OCRPicture.maxPixelSize` on its long side
  /// (R14b), decoded here so Vision never works on the full image.
  ///
  /// All of it runs in its own autorelease pool (R14b). Vision autoreleases
  /// large objects, and a worker thread may not drain its pool between
  /// reads: 20 reads of text-heavy 2,880 x 1,800 screenshots in a loop with
  /// no pool left 160 to 280 MB (peak 278 to 386 MB, over the 250 MB cap);
  /// with a pool per read 86 to 102 MB (peak 205 to 222 MB).
  static func recognize(
    _ image: OCRImage, with request: VNRecognizeTextRequest,
    onPicture: (@Sendable (CGImage) -> Void)?, beforePerform: (@Sendable () -> Void)?
  ) throws -> [String] {
    try autoreleasepool {
      let picture = try OCRPicture.make(image)
      onPicture?(picture)
      let handler = VNImageRequestHandler(cgImage: picture)
      beforePerform?()
      try handler.perform([request])
      return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
    }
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
