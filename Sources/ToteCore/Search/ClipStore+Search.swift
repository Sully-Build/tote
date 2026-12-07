import Foundation
import GRDB

/// Where the next page of a search starts: just after this clip in the
/// newest-first order. A position, not an offset, so a clip that is copied
/// again while the user scrolls (and jumps to the top) is not shown twice
/// and does not push another clip off the page.
public struct SearchCursor: Sendable, Equatable {
  public var copiedAt: Date
  public var id: Clip.ID

  init(after clip: Clip) {
    copiedAt = clip.copiedAt
    id = clip.id
  }
}

/// One page of search results, newest first.
public struct SearchPage: Sendable, Equatable {
  public var clips: [Clip]
  /// Pass to the next `search` call to get the page after this one. `nil`
  /// when there are no more clips.
  public var next: SearchCursor?
}

extension ClipStore {
  /// Trigram full-text search needs at least 3 characters (unicode scalars)
  /// per term. A shorter term ("東京", "go") is matched with a plain scan
  /// instead, which lower-cases the text of every row it checks, so it only
  /// checks this many newest clips, plus pinned and favourite clips (or only
  /// the full-text hits, when the query also has a longer term). Search runs as the user types;
  /// without a bound a 1-character term would scan the whole history on
  /// every key.
  public static let shortTermWindow = 2_000

  /// Clips that match every part of `query`, newest first (last copy time,
  /// then newest id). Free-text terms must all match (text or OCR text,
  /// ignoring case); `@type` kinds, `@tag` tags, `@app` names and the category narrow
  /// the result. An empty query lists every clip.
  ///
  /// `textPrefix` cuts `text` and `ocrText` of each result to that many
  /// unicode scalars, in SQLite, so a page of huge clips never loads their
  /// whole text (the shelf passes `ShelfCard.scanLimit`). `nil`: whole.
  public func search(
    _ query: SearchQuery, limit: Int, after cursor: SearchCursor? = nil, textPrefix: Int? = nil
  ) throws -> SearchPage {
    try search(
      query, limit: limit, after: cursor, textPrefix: textPrefix,
      shortTermWindow: Self.shortTermWindow)
  }

  func search(
    _ query: SearchQuery, limit: Int, after cursor: SearchCursor? = nil, textPrefix: Int? = nil,
    shortTermWindow: Int, lowercaseFunction lower: String = DatabaseFunction.lowercase.name
  ) throws -> SearchPage {
    guard limit > 0 else { return SearchPage(clips: [], next: nil) }
    var sql = Self.conditions(for: query, shortTermWindow: shortTermWindow, lower: lower)
    if let cursor {
      let time = cursor.copiedAt.timeIntervalSince1970
      sql.add("(copied_at < ? OR (copied_at = ? AND id < ?))", time, time, cursor.id)
    }

    // One extra row says whether another page exists.
    let statement = """
      SELECT \(Self.clipColumns(textPrefix: textPrefix)) FROM clips
      WHERE \(sql.whereClause)
      ORDER BY copied_at DESC, id DESC LIMIT ?
      """
    let arguments = sql.arguments + [limit + 1]
    var clips = try database.read { db in
      try Row.fetchAll(db, sql: statement, arguments: StatementArguments(arguments))
        .map(Self.clip(from:))
    }
    let hasMore = clips.count > limit
    if hasMore { clips.removeLast() }
    return SearchPage(clips: clips, next: hasMore ? clips.last.map(SearchCursor.init(after:)) : nil)
  }

  /// R14d: the ids of the clips `search` would list for `query` from just
  /// after `cursor` down to and including the clip at `end` (to the end
  /// when `nil`), newest first. Only the `id` column is read: the shelf
  /// checks the cards it already holds with this instead of reading every
  /// one of them again after each copy.
  public func searchIDs(
    _ query: SearchQuery, after cursor: SearchCursor, through end: SearchCursor?
  ) throws -> [Clip.ID] {
    var sql = Self.conditions(
      for: query, shortTermWindow: Self.shortTermWindow,
      lower: DatabaseFunction.lowercase.name)
    let time = cursor.copiedAt.timeIntervalSince1970
    sql.add("(copied_at < ? OR (copied_at = ? AND id < ?))", time, time, cursor.id)
    if let end {
      let endTime = end.copiedAt.timeIntervalSince1970
      sql.add("(copied_at > ? OR (copied_at = ? AND id >= ?))", endTime, endTime, end.id)
    }
    let statement = """
      SELECT id FROM clips WHERE \(sql.whereClause) ORDER BY copied_at DESC, id DESC
      """
    return try database.read { db in
      try Clip.ID.fetchAll(db, sql: statement, arguments: StatementArguments(sql.arguments))
    }
  }

  /// R14d: these clips, with `text` and `ocrText` cut as `search` cuts
  /// them. A clip that is gone is left out; the order is not kept. The ids
  /// go in chunks, under SQLite's limit of bound arguments.
  public func clips(ids: [Clip.ID], textPrefix: Int?) throws -> [Clip] {
    try database.read { db in
      var clips: [Clip] = []
      for start in stride(from: 0, to: ids.count, by: Self.categoryChunk) {
        let chunk = ids[start..<min(start + Self.categoryChunk, ids.count)]
        let marks = Array(repeating: "?", count: chunk.count).joined(separator: ", ")
        clips += try Row.fetchAll(
          db,
          sql: """
            SELECT \(Self.clipColumns(textPrefix: textPrefix)) FROM clips WHERE id IN (\(marks))
            """,
          arguments: StatementArguments(Array(chunk))
        ).map(Self.clip(from:))
      }
      return clips
    }
  }

  /// The WHERE conditions of `query`, shared by `search` and `searchIDs`
  /// so the two can never disagree on which clips match.
  private static func conditions(for query: SearchQuery, shortTermWindow: Int, lower: String)
    -> SearchSQL
  {
    var sql = SearchSQL()

    let longTerms = query.terms.filter { !Self.isShortTerm($0) }
    let shortTerms = query.terms.filter(Self.isShortTerm)
    let ftsCondition = "id IN (SELECT rowid FROM clips_fts WHERE clips_fts MATCH ?)"
    let phrases = Self.ftsPhrases(longTerms)
    if !longTerms.isEmpty {
      sql.add(ftsCondition, phrases)
    }
    if !shortTerms.isEmpty {
      // The short-term match lower-cases every row it sees, so it must only
      // see a bounded set of rows: the full-text hits when a long term is
      // there, else the newest clips plus pinned and favourite ones.
      // SQLite may evaluate AND terms in any order, but CASE is documented
      // to short-circuit, so the guard always runs first.
      let guardSQL: String
      var arguments: [any DatabaseValueConvertible]
      if longTerms.isEmpty {
        guardSQL = """
          id IN (SELECT id FROM clips ORDER BY copied_at DESC, id DESC LIMIT ?)
            OR is_pinned OR is_favourite
          """
        arguments = [shortTermWindow]
      } else {
        guardSQL = ftsCondition
        arguments = [phrases]
      }
      var matches: [String] = []
      for term in shortTerms {
        let needle = term.lowercased()
        matches.append("(instr(\(lower)(text), ?) > 0 OR instr(\(lower)(ocr_text), ?) > 0)")
        arguments += [needle, needle]
      }
      sql.add(
        "(CASE WHEN \(guardSQL) THEN \(matches.joined(separator: " AND ")) ELSE 0 END)",
        arguments: arguments)
    }
    if !query.kinds.isEmpty {
      let kinds = query.kinds.map(\.rawValue).sorted()
      sql.add(
        "kind IN (\(Array(repeating: "?", count: kinds.count).joined(separator: ", ")))", kinds)
    }
    // One condition per tag, so a clip must have them all. The index on
    // `clip_tags.tag` serves each lookup.
    for tag in query.tags.map(\.rawValue).sorted() {
      sql.add("id IN (SELECT clip_id FROM clip_tags WHERE tag = ?)", tag)
    }
    if !query.apps.isEmpty {
      var parts: [String] = []
      var values: [String] = []
      for app in query.apps.sorted() {
        parts.append(
          "instr(\(lower)(source_app_name), ?) > 0 OR instr(\(lower)(source_app), ?) > 0")
        values += [app, app]
      }
      sql.add("(" + parts.joined(separator: " OR ") + ")", values)
    }
    if let category = query.category {
      sql.add("id IN (SELECT clip_id FROM clip_categories WHERE category_id = ?)", category)
    }
    if query.favouritesOnly {
      sql.add("is_favourite")
    }
    if query.screenshotsOnly {
      let apps = ScreenshotSource.bundleIDs.sorted()
      sql.add(
        "(is_screenshot OR (kind = ? AND source_app IN (\(Array(repeating: "?", count: apps.count).joined(separator: ", ")))))",
        [ClipKind.image.rawValue] + apps)
    }
    return sql
  }

  /// Under 3 unicode scalars: the trigram index cannot find it.
  static func isShortTerm(_ term: String) -> Bool {
    term.unicodeScalars.count < 3
  }

  /// Each term as an FTS5 phrase in double quotes (a `"` inside is doubled),
  /// so `OR`, `NEAR(`, `*` and quotes the user types are searched as text
  /// and never read as query syntax. Phrases side by side must all match.
  static func ftsPhrases(_ terms: [String]) -> String {
    terms.map { "\"" + $0.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }
      .joined(separator: " ")
  }
}

/// WHERE conditions and their arguments, built side by side so a `?` can
/// never pair with the wrong value. User text only ever goes in arguments.
private struct SearchSQL {
  var conditions: [String] = []
  var arguments: [any DatabaseValueConvertible] = []

  var whereClause: String { conditions.isEmpty ? "1" : conditions.joined(separator: " AND ") }

  mutating func add(_ condition: String, _ values: any DatabaseValueConvertible...) {
    conditions.append(condition)
    arguments += values
  }

  mutating func add(_ condition: String, arguments values: [any DatabaseValueConvertible]) {
    conditions.append(condition)
    arguments += values
  }

  mutating func add(_ condition: String, _ values: [String]) {
    conditions.append(condition)
    arguments += values.map { $0 as any DatabaseValueConvertible }
  }
}
