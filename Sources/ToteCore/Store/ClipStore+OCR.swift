import Foundation
import GRDB

/// What one OCR read of an image clip gave.
public enum OCROutcome: Sendable, Equatable {
  /// The image was read. Blank text means the image has no text.
  case read(String)
  /// The image could not be read.
  case failed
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
    switch outcome {
    case .read(let read):
      state = .done
      text = read.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : read
    case .failed:
      state = .failed
      text = nil
    }
    try database.write { db in
      try db.execute(
        sql: "UPDATE clips SET ocr_text = ?, ocr_state = ? WHERE id = ?",
        arguments: [text, state.rawValue, clipID])
      if db.changesCount == 0 { throw ClipStoreError.clipNotFound(clipID) }
    }
  }
}
