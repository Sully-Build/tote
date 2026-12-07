import Foundation
import Testing

@testable import ToteCore

@Suite struct ClipStoreCategoryTests {
  let clock = ManualClock()

  @Test func categoriesListInTheOrderTheyWereMade() throws {
    let store = try StoreFixtures.inMemoryStore(clock: clock)
    let colors = try store.createCategory(name: "Brand")
    let email = try store.createCategory(name: "Replies")

    #expect(try store.categories() == [colors, email])
    #expect(colors.position == 0 && email.position == 1)
  }

  @Test func aClipCanBeInSeveralCategoriesAndAddingTwiceIsHarmless() throws {
    let store = try StoreFixtures.inMemoryStore(clock: clock)
    let a = try store.createCategory(name: "A")
    let b = try store.createCategory(name: "B")
    let clip = try store.insert(StoreFixtures.text("in two")).clip.id

    try store.add(clipID: clip, to: b.id)
    try store.add(clipID: clip, to: a.id)
    try store.add(clipID: clip, to: a.id)

    #expect(try store.categoryIDs(of: clip) == [a.id, b.id])
    #expect(try store.clipIDs(in: a.id) == [clip])
  }

  @Test func clipsInACategoryAreNewestCopyFirst() throws {
    let store = try StoreFixtures.inMemoryStore(clock: clock)
    let category = try store.createCategory(name: "C")
    let old = try store.insert(StoreFixtures.text("old")).clip.id
    clock.advance(seconds: 5)
    let new = try store.insert(StoreFixtures.text("new")).clip.id
    try store.add(clipID: old, to: category.id)
    try store.add(clipID: new, to: category.id)

    #expect(try store.clipIDs(in: category.id) == [new, old])
  }

  @Test func removingAClipFromACategoryKeepsTheClip() throws {
    let store = try StoreFixtures.inMemoryStore(clock: clock)
    let category = try store.createCategory(name: "C")
    let clip = try store.insert(StoreFixtures.text("stay")).clip.id
    try store.add(clipID: clip, to: category.id)

    try store.remove(clipID: clip, from: category.id)

    #expect(try store.clipIDs(in: category.id).isEmpty)
    #expect(try store.clip(id: clip) != nil)
  }

  @Test func deletingACategoryKeepsItsClips() throws {
    let store = try StoreFixtures.inMemoryStore(clock: clock)
    let category = try store.createCategory(name: "Gone")
    let clip = try store.insert(StoreFixtures.text("stay")).clip.id
    try store.add(clipID: clip, to: category.id)

    try store.deleteCategory(id: category.id)

    #expect(try store.categories().isEmpty)
    #expect(try store.categoryIDs(of: clip).isEmpty)
    #expect(try store.clip(id: clip) != nil)
  }

  @Test func unknownClipsAndCategoriesThrow() throws {
    let store = try StoreFixtures.inMemoryStore(clock: clock)
    let category = try store.createCategory(name: "C")
    let clip = try store.insert(StoreFixtures.text("x")).clip.id

    #expect(throws: ClipStoreError.clipNotFound(99)) { try store.add(clipID: 99, to: category.id) }
    #expect(throws: ClipStoreError.categoryNotFound(99)) { try store.add(clipID: clip, to: 99) }
    #expect(throws: ClipStoreError.categoryNotFound(99)) { try store.deleteCategory(id: 99) }
  }

  // MARK: S12: rename, colour, membership on cards

  @Test func aCategoryCanBeMadeWithAColourAndHasNoneByDefault() throws {
    let store = try StoreFixtures.inMemoryStore(clock: clock)
    let plain = try store.createCategory(name: "Plain")
    let tinted = try store.createCategory(name: "Tinted", color: .teal)

    #expect(plain.color == nil)
    #expect(tinted.color == .teal)
    #expect(try store.categories().map(\.color) == [nil, .teal])
  }

  @Test func renamingKeepsTheIdThePositionAndTheClips() throws {
    let store = try StoreFixtures.inMemoryStore(clock: clock)
    _ = try store.createCategory(name: "First")
    let category = try store.createCategory(name: "Old name")
    let clip = try store.insert(StoreFixtures.text("kept")).clip.id
    try store.add(clipID: clip, to: category.id)

    try store.renameCategory(id: category.id, to: "New name")

    let renamed = try #require(try store.categories().last)
    #expect(renamed == ClipCategory(id: category.id, name: "New name", position: 1))
    #expect(try store.clipIDs(in: category.id) == [clip])
  }

  @Test func recolouringSetsAndClearsTheColour() throws {
    let store = try StoreFixtures.inMemoryStore(clock: clock)
    let category = try store.createCategory(name: "C")

    try store.setCategoryColor(id: category.id, .purple)
    #expect(try store.categories().first?.color == .purple)

    try store.setCategoryColor(id: category.id, nil)
    #expect(try store.categories().first?.color == nil)
  }

  @Test func renamingOrRecolouringAMissingCategoryThrows() throws {
    let store = try StoreFixtures.inMemoryStore(clock: clock)

    #expect(throws: ClipStoreError.categoryNotFound(42)) {
      try store.renameCategory(id: 42, to: "x")
    }
    #expect(throws: ClipStoreError.categoryNotFound(42)) {
      try store.setCategoryColor(id: 42, .red)
    }
  }

  /// A newer Tote may add colours. An older one that reads a name it does
  /// not know shows the category with no colour, and does not fail.
  @Test func aColourNameThisVersionDoesNotKnowReadsAsNoColour() throws {
    let store = try StoreFixtures.inMemoryStore(clock: clock)
    let category = try store.createCategory(name: "C")
    try store.database.write { db in
      try db.execute(
        sql: "UPDATE categories SET color = 'ultraviolet' WHERE id = ?", arguments: [category.id])
    }

    #expect(try store.categories().first?.color == nil)
  }
}
