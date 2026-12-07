import Foundation
import Testing

@testable import ToteCore

/// Which auto-tags a card shows as labels next to its age, in what order,
/// with what words, and what a click on one types into the search box
/// (item R13, user decision Q18).
@Suite struct ShelfTagLabelTests {
  // MARK: which labels, in what order

  static let choiceCases: [(tags: Set<AutoTag>, labels: [String])] = [
    ([], []),
    ([.error], ["error"]),
    ([.stackTrace], ["stack trace"]),
    ([.terminalOutput], ["output"]),
    // A Node error with its trace: both show, error first.
    ([.error, .stackTrace], ["error", "stack trace"]),
    ([.stackTrace, .terminalOutput], ["stack trace", "output"]),
    ([.error, .terminalOutput], ["error", "output"]),
    // Three content tags: at most 2 show; output is the one left out.
    ([.error, .stackTrace, .terminalOutput], ["error", "stack trace"]),
    // Kind tags repeat what the card already shows (a JSON card says JSON),
    // and `@json` filters the kind, not the tag: they never get a label.
    ([.json], []),
    ([.url], []),
    ([.color], []),
    ([.code], []),
    ([.code, .error], ["error"]),
    (Set(AutoTag.allCases), ["error", "stack trace"]),
  ]

  @Test(arguments: choiceCases)
  func labelsFollowTheTagPriority(_ test: (tags: Set<AutoTag>, labels: [String])) {
    #expect(ShelfTagLabel.labels(for: test.tags).map(\.text) == test.labels)
  }

  @Test func neverMoreThanTwo() {
    #expect(ShelfTagLabel.limit == 2)
    #expect(ShelfTagLabel.labels(for: Set(AutoTag.allCases)).count == 2)
  }

  // MARK: words and filters

  static let wordCases: [(tag: AutoTag, text: String?, filter: String?)] = [
    (.error, "error", "@error"),
    (.stackTrace, "stack trace", "@stacktrace"),
    (.terminalOutput, "output", "@output"),
    (.json, nil, nil),
    (.url, nil, nil),
    (.color, nil, nil),
    (.code, nil, nil),
  ]

  @Test(arguments: wordCases)
  func eachLabelHasShortWordsAndItsFilter(_ test: (tag: AutoTag, text: String?, filter: String?)) {
    let label = ShelfTagLabel(test.tag)
    #expect(label?.text == test.text)
    #expect(label?.filter == test.filter)
  }

  /// The filter a click types is one the search box reads as this very
  /// tag, and as nothing else. A label whose word the parser took as an app
  /// name (`@stack trace` reads as app "stack" plus the word "trace") would
  /// empty the shelf instead of filtering it.
  @Test(arguments: AutoTag.allCases)
  func theFilterReadsBackAsTheSameTag(_ tag: AutoTag) {
    guard let label = ShelfTagLabel(tag) else { return }
    let query = SearchQuery.parse(label.filter)
    #expect(query.tags == [tag])
    #expect(query.terms.isEmpty && query.apps.isEmpty && query.kinds.isEmpty)
  }

  // MARK: the search text a click leaves

  static let searchCases: [(before: String, tag: AutoTag, after: String)] = [
    // An empty box gets the filter alone, as if the user typed it.
    ("", .error, "@error"),
    ("   ", .stackTrace, "@stacktrace"),
    // A search in progress is kept: the clicked card matches it, so the
    // shelf narrows and the card stays.
    ("timeout", .error, "timeout @error"),
    ("timeout  ", .terminalOutput, "timeout @output"),
    ("@error", .stackTrace, "@error @stacktrace"),
    // Already filtered by that tag (any of its words): nothing changes.
    ("@error", .error, "@error"),
    ("@errors timeout", .error, "@errors timeout"),
    ("@stack-trace", .stackTrace, "@stack-trace"),
    // An open quote would swallow the filter as text: it is closed first.
    ("\"connection refused", .error, "\"connection refused\" @error"),
    ("\u{201C}connection refused", .error, "\u{201C}connection refused\" @error"),
    // A word that only looks like the filter is not the filter.
    ("ana@error.com", .error, "ana@error.com @error"),
  ]

  @Test(arguments: searchCases)
  func aClickAddsTheFilterToTheSearch(_ test: (before: String, tag: AutoTag, after: String)) throws
  {
    let label = try #require(ShelfTagLabel(test.tag))
    let after = label.searchText(adding: test.before)
    #expect(after == test.after)
    #expect(SearchQuery.parse(after).tags.contains(test.tag))
  }
}
