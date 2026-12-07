import Foundation
import GRDB
import Testing

@testable import ToteCore

/// Auto-tags (S5 `Detection.tags`) are stored with the clip, so search and
/// the shelf can filter by them without running detection again.
@Suite struct ClipStoreTagTests {
  let clock = ManualClock()

  static func tagged(_ text: String, _ tags: Set<AutoTag>) -> NewClip {
    var clip = StoreFixtures.text(text)
    clip.tags = tags
    return clip
  }

  @Test func aNewClipKeepsItsTags() throws {
    let store = try StoreFixtures.inMemoryStore(clock: clock)
    let trace = try store.insert(
      Self.tagged("TypeError: x\n    at f (a.js:1:2)", [.error, .stackTrace])
    )
    .clip.id
    let plain = try store.insert(Self.tagged("hello", [])).clip.id

    #expect(try store.tags(of: trace) == [.error, .stackTrace])
    #expect(try store.tags(of: plain) == [])
  }

  /// Every tag S5 can give survives the round trip, so a new tag cannot be
  /// added to detection and silently dropped by the store.
  @Test func everyAutoTagRoundTrips() throws {
    let store = try StoreFixtures.inMemoryStore(clock: clock)
    let id = try store.insert(Self.tagged("all", Set(AutoTag.allCases))).clip.id

    #expect(try store.tags(of: id) == Set(AutoTag.allCases))
  }

  /// A repeat copy only moves the time (S2 decision); its tags stay as first
  /// stored, like its kind and text.
  @Test func aRepeatCopyKeepsTheFirstTags() throws {
    let store = try StoreFixtures.inMemoryStore(clock: clock)
    let first = try store.insert(Self.tagged("same", [.code])).clip.id
    clock.advance(seconds: 1)
    let again = try store.insert(Self.tagged("same", [.json]))

    #expect(again.isNew == false)
    #expect(again.clip.id == first)
    #expect(try store.tags(of: first) == [.code])
  }

  @Test func deletingAClipRemovesItsTags() throws {
    let store = try StoreFixtures.inMemoryStore(clock: clock)
    let id = try store.insert(Self.tagged("gone", [.url])).clip.id

    try store.deleteClip(id: id)

    #expect(try store.tags(of: id) == [])
  }

  @Test func theSweepRemovesTheTagsOfSweptClips() throws {
    let store = try StoreFixtures.inMemoryStore(clock: clock)
    let old = try store.insert(Self.tagged("old", [.color])).clip.id
    clock.advance(days: 8)

    #expect(try store.sweep(retention: .days7) == 1)
    #expect(try store.tags(of: old) == [])
  }

  /// A history made before tags existed (migration v1 only) opens, keeps its
  /// clips, and gets the tag table; old clips simply have no tags.
  @Test func aV1HistoryIsMigratedAndKeepsItsClips() throws {
    let folder = try StoreFixtures.temporaryFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let path = folder.appendingPathComponent("tote.sqlite").path
    do {
      let pool = try DatabasePool(path: path)
      try StoreSchema.migrator.migrate(pool, upTo: "v1")
      try pool.write { db in
        try db.execute(
          sql:
            "INSERT INTO clips (content_hash, kind, text, copied_at) VALUES ('h', 'text', 'old', 1)"
        )
      }
    }

    let store = try ClipStore(dataDir: folder)

    let old = try #require(try store.recentClips(limit: 10).first)
    #expect(old.text == "old")
    #expect(try store.tags(of: old.id) == [])
    let new = try store.insert(Self.tagged("new", [.code])).clip.id
    #expect(try store.tags(of: new) == [.code])
  }

  /// A history made by the S14 build (migrations up to v2, with OCR state
  /// and the screenshot flag) moves to v3 and keeps its clips.
  @Test func aV2HistoryIsMigratedAndKeepsItsClips() throws {
    let folder = try StoreFixtures.temporaryFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let path = folder.appendingPathComponent("tote.sqlite").path
    do {
      let pool = try DatabasePool(path: path)
      try StoreSchema.migrator.migrate(pool, upTo: "v2-ocr-and-screenshots")
      try pool.write { db in
        try db.execute(
          sql: """
            INSERT INTO clips (content_hash, kind, text, copied_at) VALUES ('t', 'text', 'old text', 1);
            INSERT INTO clips (content_hash, kind, copied_at, ocr_state, is_screenshot)
            VALUES ('i', 'image', 2, 'pending', 1);
            """)
      }
    }

    let store = try ClipStore(dataDir: folder)

    let clips = try store.recentClips(limit: 10)
    #expect(clips.map(\.kind) == [.image, .text])
    #expect(clips.map(\.isScreenshot) == [true, false])
    #expect(try clips.map { try store.tags(of: $0.id) } == [[], []])
    let new = try store.insert(Self.tagged("new", [.json])).clip.id
    #expect(try store.tags(of: new) == [.json])
  }
}
