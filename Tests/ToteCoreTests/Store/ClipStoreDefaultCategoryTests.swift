import Foundation
import GRDB
import Testing

@testable import ToteCore

/// R5: the host's default categories in the store. The record of seen ids
/// lives in the history, next to the categories it guards, so a restart,
/// a new host release or Clear history never brings back a default the
/// user deleted.
@Suite struct ClipStoreDefaultCategoryTests {
  let clock = ManualClock()

  static let prompts = HostDefaultCategory(id: "prompts", name: "Prompts", color: .purple)
  static let snippets = HostDefaultCategory(id: "snippets", name: "Snippets", color: .teal)

  @Test func theFirstListIsAddedInOrderAfterTheUsersCategoriesAndRecorded() throws {
    let store = try StoreFixtures.inMemoryStore(clock: clock)
    let work = try store.createCategory(name: "Work")

    let added = try store.addDefaultCategories([Self.prompts, Self.snippets])

    #expect(added == ["prompts", "snippets"])
    let categories = try store.categories()
    #expect(categories.map(\.name) == ["Work", "Prompts", "Snippets"])
    #expect(categories.map(\.color) == [nil, .purple, .teal])
    #expect(categories.map(\.position) == [work.position, work.position + 1, work.position + 2])
    #expect(try store.seenDefaultCategoryIDs() == ["prompts", "snippets"])
  }

  @Test func theSameListAgainAddsNothing() throws {
    let store = try StoreFixtures.inMemoryStore(clock: clock)
    try store.addDefaultCategories([Self.prompts, Self.snippets])

    let again = try store.addDefaultCategories([Self.prompts, Self.snippets])

    #expect(again.isEmpty)
    #expect(try store.categories().map(\.name) == ["Prompts", "Snippets"])
  }

  @Test func aDefaultTheUserChangedOrDeletedIsNeverAddedOrChangedAgain() throws {
    let store = try StoreFixtures.inMemoryStore(clock: clock)
    try store.addDefaultCategories([Self.prompts, Self.snippets])
    let added = try store.categories()
    try store.renameCategory(id: added[0].id, to: "My prompts")
    try store.setCategoryColor(id: added[0].id, .red)
    try store.deleteCategory(id: added[1].id)

    // The host also renamed and recoloured its defaults in a new release.
    let changedByHost = [
      HostDefaultCategory(id: "prompts", name: "AI prompts", color: .green),
      HostDefaultCategory(id: "snippets", name: "Snippets", color: .blue),
    ]
    #expect(try store.addDefaultCategories(changedByHost).isEmpty)

    #expect(
      try store.categories() == [
        ClipCategory(id: added[0].id, name: "My prompts", position: added[0].position, color: .red)
      ])
  }

  @Test func aDefaultWithANameTheUserHasIsRecordedAndNotAddedTwice() throws {
    let store = try StoreFixtures.inMemoryStore(clock: clock)
    let own = try store.createCategory(name: "PROMPTS")

    #expect(try store.addDefaultCategories([Self.prompts]).isEmpty)
    #expect(try store.categories() == [own])
    #expect(try store.seenDefaultCategoryIDs() == ["prompts"])

    // Recorded: once the user renames their own, the default stays away.
    try store.renameCategory(id: own.id, to: "Old prompts")
    #expect(try store.addDefaultCategories([Self.prompts]).isEmpty)
    #expect(try store.categories().map(\.name) == ["Old prompts"])
  }

  @Test func aNewDefaultLaterIsTheOnlyOneAdded() throws {
    let store = try StoreFixtures.inMemoryStore(clock: clock)
    try store.addDefaultCategories([Self.prompts])
    try store.deleteCategory(id: try #require(try store.categories().first).id)

    let added = try store.addDefaultCategories([Self.prompts, Self.snippets])

    #expect(added == ["snippets"])
    #expect(try store.categories().map(\.name) == ["Snippets"])
  }

  @Test func aDefaultTheHostNoLongerSendsStaysWithItsClips() throws {
    let store = try StoreFixtures.inMemoryStore(clock: clock)
    try store.addDefaultCategories([Self.prompts, Self.snippets])
    let category = try #require(try store.categories().first)
    let clip = try store.insert(StoreFixtures.text("kept")).clip.id
    try store.add(clipID: clip, to: category.id)

    #expect(try store.addDefaultCategories([Self.snippets]).isEmpty)
    #expect(try store.addDefaultCategories([]).isEmpty)

    #expect(try store.categories().map(\.name) == ["Prompts", "Snippets"])
    #expect(try store.clipIDs(in: category.id) == [clip])
  }

  @Test func theSeenRecordOutlivesARestart() throws {
    try StoreFixtures.withTemporaryFolder { folder in
      do {
        let store = try ClipStore(dataDir: folder)
        try store.addDefaultCategories([Self.prompts])
        try store.deleteCategory(id: try #require(try store.categories().first).id)
      }

      let reopened = try ClipStore(dataDir: folder)

      #expect(try reopened.addDefaultCategories([Self.prompts]).isEmpty)
      #expect(try reopened.categories().isEmpty)
    }
  }

  /// FIX: Clear history keeps the categories. It keeps the seen record
  /// too, or a default the user deleted would come back at the next start.
  @Test func clearHistoryKeepsTheDefaultsAndTheSeenRecord() throws {
    let store = try StoreFixtures.inMemoryStore(clock: clock)
    try store.addDefaultCategories([Self.prompts, Self.snippets])
    try store.deleteCategory(id: try #require(try store.categories().last).id)
    try store.insert(StoreFixtures.text("gone"))

    #expect(try store.clearHistory() == 1)

    #expect(try store.categories().map(\.name) == ["Prompts"])
    #expect(try store.seenDefaultCategoryIDs() == ["prompts", "snippets"])
    #expect(try store.addDefaultCategories([Self.prompts, Self.snippets]).isEmpty)
  }

  /// S18: a damaged database is moved aside and a new, empty history
  /// starts. The seen record was in the damaged file, so the defaults are
  /// added again into the new history, as on a first start.
  @Test func afterADamagedStoreIsReplacedTheDefaultsAreAddedAgain() throws {
    try StoreFixtures.withTemporaryFolder { folder in
      do {
        let store = try ClipStore(dataDir: folder)
        try store.addDefaultCategories([Self.prompts])
        try store.deleteCategory(id: try #require(try store.categories().first).id)
      }
      let garbage = Data((0..<8_192).map { UInt8(truncatingIfNeeded: $0 &* 31 &+ 7) })
      try garbage.write(to: folder.appendingPathComponent(ClipStore.databaseFileName))

      let opened = try ClipStore.openRecoveringDamage(dataDir: folder)

      #expect(opened.recoveredFromDamage)
      #expect(try opened.store.addDefaultCategories([Self.prompts]) == ["prompts"])
      #expect(try opened.store.categories().map(\.name) == ["Prompts"])
    }
  }

  /// A history from before R5 gets an empty record and keeps its
  /// categories and their clips; a default named like one of them is not
  /// added twice.
  @Test func aHistoryFromBeforeDefaultsKeepsItsCategories() throws {
    try StoreFixtures.withTemporaryFolder { folder in
      do {
        let old = try DatabaseQueue(
          path: folder.appendingPathComponent(ClipStore.databaseFileName).path)
        try StoreSchema.migrator.migrate(old, upTo: "v5-ocr-retry")
        try old.write { db in
          try db.execute(
            sql: "INSERT INTO categories (name, position, color) VALUES ('Prompts', 0, 'red')")
          try db.execute(
            sql: """
              INSERT INTO clips (content_hash, kind, text, copied_at)
              VALUES ('hash-kept', 'text', 'kept across the upgrade', 1800000000)
              """)
          try db.execute(sql: "INSERT INTO clip_categories (clip_id, category_id) VALUES (1, 1)")
        }
      }

      let store = try ClipStore(dataDir: folder)
      #expect(try store.clipCount() == 1)
      #expect(try store.clipIDs(in: 1) == [1])

      #expect(try store.seenDefaultCategoryIDs().isEmpty)
      #expect(try store.addDefaultCategories([Self.prompts, Self.snippets]) == ["snippets"])
      #expect(
        try store.categories().map { "\($0.name) \($0.color?.rawValue ?? "-")" } == [
          "Prompts red", "Snippets teal",
        ])
      #expect(try store.clipIDs(in: 1) == [1])
      #expect(try store.categoryIDs(of: 1) == [1])
    }
  }
}
