import Foundation
import GRDB
import Testing

@testable import ToteCore

/// Search itself is S6. These tests pin the contract S6 builds on: the
/// `clips_fts` table follows every change to clip text and OCR text.
@Suite struct ClipStoreFullTextTests {
  let clock = ManualClock()

  private func matches(_ store: ClipStore, _ term: String) throws -> [Clip.ID] {
    try store.database.read { db in
      try Int64.fetchAll(
        db, sql: "SELECT rowid FROM clips_fts WHERE clips_fts MATCH ? ORDER BY rowid",
        arguments: ["\"\(term)\""])
    }
  }

  @Test func insertedTextIsFoundInsideWordsAndInJapanese() throws {
    let store = try StoreFixtures.inMemoryStore(clock: clock)
    let english = try store.insert(StoreFixtures.text("Object.defineProperties(target)")).clip.id
    let japanese = try store.insert(StoreFixtures.text("東京タワーに行く")).clip.id

    #expect(try matches(store, "properti") == [english])
    #expect(try matches(store, "京タワ") == [japanese])
  }

  @Test func ocrTextIsIndexedWhenItIsSetAndForgottenWhenCleared() throws {
    let store = try StoreFixtures.inMemoryStore(clock: clock)
    let image = try store.insert(StoreFixtures.image(bytes: 100)).clip.id

    try store.setOCRText("Invoice total 4,200", clipID: image)
    #expect(try matches(store, "invoice") == [image])

    try store.setOCRText(nil, clipID: image)
    #expect(try matches(store, "invoice").isEmpty)
  }

  @Test func deletedAndSweptClipsLeaveTheIndex() throws {
    let store = try StoreFixtures.inMemoryStore(clock: clock)
    let deleted = try store.insert(StoreFixtures.text("delete me please")).clip.id
    try store.insert(StoreFixtures.text("sweep me please"))
    try store.deleteClip(id: deleted)
    clock.advance(days: 31)
    try store.sweep(retention: .days30)

    #expect(try matches(store, "please").isEmpty)
  }
}
