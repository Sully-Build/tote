import Foundation
import GRDB

/// What one OCR read of an image clip gave.
public enum OCROutcome: Sendable, Equatable {
  /// The image was read. Blank text means the image has no text.
  case read(String)
  /// The image cannot be read, and never will be (not an image, too large,
  /// a picture Vision cannot decode).
  case failed
  /// The read failed for a reason that may pass: Vision's text model broke,
  /// or both tries ran past the time limit. The clip is `failed` now, and
  /// the next launch reads it once more (`requeueOCRRetries()`).
  case failedForNow
}

/// Whether a failed OCR read gets one more try at the next launch. Stored
/// as `clips.ocr_retry`.
enum OCRRetry: Int {
  /// No more read is owed: the read never failed, or cannot pass.
  case none = 0
  /// Failed for a reason that may pass; the next launch reads it again.
  case owed = 1
  /// The one more read was given. A clip that fails again stays failed, so
  /// an image that always breaks Vision is not read on every launch.
  case used = 2
}

extension ClipStore {
  /// The newest image clip that still waits for OCR, or `nil` when none
  /// does. Newest first, because the user most likely searches for what they
  /// just took.
  public func nextClipAwaitingOCR() throws -> Clip.ID? {
    try database.read { db in
      try Clip.ID.fetchOne(
        db, sql: Self.nextClipAwaitingOCRSQL, arguments: [OCRState.pending.rawValue])
    }
  }

  /// Uses the partial index `clips_ocr_pending`; a test checks the plan, so
  /// a change here that loses the index fails at once.
  static let nextClipAwaitingOCRSQL = """
    SELECT id FROM clips WHERE ocr_state = ?
    ORDER BY copied_at DESC, id DESC LIMIT 1
    """

  /// Records an OCR read and ends the clip's wait. The text goes into the
  /// full-text index with the clip's own text, so search finds it.
  public func recordOCR(_ outcome: OCROutcome, clipID: Clip.ID) throws {
    let state: OCRState
    let text: String?
    // A read that may pass owes one more try, unless it was that try.
    var retry = "ocr_retry"
    switch outcome {
    case .read(let read):
      state = .done
      text = read.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : read
    case .failed:
      state = .failed
      text = nil
    case .failedForNow:
      state = .failed
      text = nil
      retry = """
        CASE WHEN ocr_retry = \(OCRRetry.none.rawValue) THEN \(OCRRetry.owed.rawValue)
        ELSE ocr_retry END
        """
    }
    try database.write { db in
      try db.execute(
        sql: "UPDATE clips SET ocr_text = ?, ocr_state = ?, ocr_retry = \(retry) WHERE id = ?",
        arguments: [text, state.rawValue, clipID])
      if db.changesCount == 0 { throw ClipStoreError.clipNotFound(clipID) }
    }
  }

  /// Puts every failed clip that is owed one more read back in the OCR
  /// queue, and marks that read as given. The OCR worker calls it once per
  /// launch (`OCRWorker.drain()`), so a failure that passes (another app
  /// held Vision's model) does not leave the image unsearchable for good,
  /// and a failure that does not pass costs one read, not one per launch.
  ///
  /// - Returns: how many clips wait for OCR again.
  @discardableResult
  public func requeueOCRRetries() throws -> Int {
    try database.write { db in
      try db.execute(
        sql: "UPDATE clips SET ocr_state = ?, ocr_retry = ? WHERE ocr_state = ? AND ocr_retry = ?",
        arguments: [
          OCRState.pending.rawValue, OCRRetry.used.rawValue, OCRState.failed.rawValue,
          OCRRetry.owed.rawValue,
        ])
      return db.changesCount
    }
  }
}
