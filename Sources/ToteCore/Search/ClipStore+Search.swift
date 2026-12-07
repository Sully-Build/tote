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
  /// instead, which reads every row, so it only looks at this many newest
  /// clips, plus pinned and favourite clips. Search runs as the user types;
  /// without a bound a 1-character term would scan the whole history on
  /// every key.
  public static let shortTermWindow = 2_000

  /// Clips that match every part of `query`, newest first (last copy time,
  /// then newest id). Free-text terms must all match (text or OCR text,
  /// ignoring case); `@type` kinds, `@app` names and the category narrow
  /// the result. An empty query lists every clip.
  public func search(_ query: SearchQuery, limit: Int, after cursor: SearchCursor? = nil) throws
    -> SearchPage
  {
    try search(query, limit: limit, after: cursor, shortTermWindow: Self.shortTermWindow)
  }

  func search(
    _ query: SearchQuery, limit: Int, after cursor: SearchCursor? = nil, shortTermWindow: Int
  ) throws -> SearchPage {
    guard limit > 0 else { return SearchPage(clips: [], next: nil) }
    var sql = SearchSQL()
    let lower = DatabaseFunction.lowercase.name

    let longTerms = query.terms.filter { !Self.isShortTerm($0) }
    let shortTerms = query.terms.filter(Self.isShortTerm)
    if !longTerms.isEmpty {
      sql.add(
        "id IN (SELECT rowid FROM clips_fts WHERE clips_fts MATCH ?)",
        Self.ftsPhrases(longTerms))
    }
    for term in shortTerms {
      let needle = term.lowercased()
      sql.add(
        "(instr(\(lower)(text), ?) > 0 OR instr(\(lower)(ocr_text), ?) > 0)", needle, needle)
    }
    if !shortTerms.isEmpty && longTerms.isEmpty {
      sql.add(
        """
        (id IN (SELECT id FROM clips ORDER BY copied_at DESC, id DESC LIMIT ?)
          OR is_pinned OR is_favourite)
        """, shortTermWindow)
    }
    if !query.kinds.isEmpty {
      let kinds = query.kinds.map(\.rawValue).sorted()
      sql.add(
        "kind IN (\(Array(repeating: "?", count: kinds.count).joined(separator: ", ")))", kinds)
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
    if let cursor {
      let time = cursor.copiedAt.timeIntervalSince1970
      sql.add("(copied_at < ? OR (copied_at = ? AND id < ?))", time, time, cursor.id)
    }

    // One extra row says whether another page exists.
    let statement = """
      SELECT \(Self.clipColumns) FROM clips
      WHERE \(sql.conditions.isEmpty ? "1" : sql.conditions.joined(separator: " AND "))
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

  mutating func add(_ condition: String, _ values: any DatabaseValueConvertible...) {
    conditions.append(condition)
    arguments += values
  }

  mutating func add(_ condition: String, _ values: [String]) {
    conditions.append(condition)
    arguments += values.map { $0 as any DatabaseValueConvertible }
  }
}
