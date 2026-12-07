import Foundation

/// An image for OCR. Small images are in the database and come as bytes;
/// large ones are blob files and come as a path, so a big screenshot is not
/// read into memory twice.
public enum OCRImage: Sendable, Equatable {
  case data(Data)
  case file(URL)
}

/// Reads the text in an image (AGENTS.md rule 2). Production uses
/// `VisionTextRecognizer`; tests use a fake, so OCR logic tests do not wait
/// on Vision.
public protocol TextRecognizer: Sendable {
  /// The text in the image, one line per text line, in reading order.
  /// Empty when the image has no text. Throws
  /// `TextRecognitionError.unreadableImage` when the image can never be
  /// read, `CancellationError` when the task is cancelled, and any other
  /// error for a failure that may pass (the OCR worker tries once more).
  func recognizeText(in image: OCRImage) async throws -> String
}

/// A recognizer failure that trying again cannot fix.
public enum TextRecognitionError: Error, Equatable, Sendable {
  /// The bytes or file are not an image the recognizer can decode, or the
  /// file is gone.
  case unreadableImage
}
