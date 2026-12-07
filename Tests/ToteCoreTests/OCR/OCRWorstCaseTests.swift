import Foundation
import GRDB
import Testing

@testable import ToteCore

/// Worst-case inputs for the OCR code that scans the store or clip content
/// (AGENTS.md, Testing rules). Budgets are 10 to 20 times the local debug
/// time.
@Suite struct OCRWorstCaseTests {
  /// A full store: many image clips already read, many text clips, and the
  /// one waiting image the oldest of all, so a scan in time order would
  /// walk every row to find it.
  @Test func findingTheNextWaitingClipInAFullStoreIsFast() throws {
    let store = try StoreFixtures.inMemoryStore()
    let rows = 50_000
    try store.database.write { db in
      let insert = try db.makeStatement(
        sql: """
          INSERT INTO clips (content_hash, kind, text, ocr_text, ocr_state, copied_at)
          VALUES (?, ?, ?, ?, ?, ?)
          """)
      try insert.execute(arguments: ["waiting", "image", nil, nil, "pending", 0])
      for index in 1..<rows {
        let isImage = index.isMultiple(of: 2)
        try insert.execute(arguments: [
          "hash-\(index)", isImage ? "image" : "text", isImage ? nil : "text \(index)",
          isImage ? "read \(index)" : nil, isImage ? "done" : nil, Double(index),
        ])
      }
    }

    // About 0.1 ms locally with the partial index, about 5 ms without it
    // (a walk over every row); the budget sits between the two.
    let next = try expectWithinBudget(.milliseconds(2)) { try store.nextClipAwaitingOCR() }

    #expect(next == 1)
  }

  /// The longest text one read can give is bounded by the image, not by
  /// Tote; a quarter of a megabyte with no line break or space is far past
  /// a full-screen screenshot of dense text.
  @Test func recordingAHugeOneLineReadIsFast() throws {
    let store = try StoreFixtures.inMemoryStore()
    let id = try store.insert(StoreFixtures.image(bytes: 100)).clip.id
    let text = String(repeating: "x7", count: 128 * 1024)

    try expectWithinBudget(.milliseconds(200)) { try store.recordOCR(.read(text), clipID: id) }

    #expect(try store.clip(id: id)?.ocrText?.utf16.count == text.utf16.count)
  }

  @Test func pickingFromAClipWithThousandsOfTypesIsFast() {
    let representations = (0..<20_000).map { index in
      StoredRepresentation(
        item: index / 4, type: .init(index == 19_999 ? "public.png" : "com.example.t\(index)"),
        byteCount: 1, content: .inline(Data([1])))
    }

    let picked = expectWithinBudget(.milliseconds(50)) { OCRImagePicker.pick(representations) }

    #expect(picked?.item == 4_999)
  }
}
