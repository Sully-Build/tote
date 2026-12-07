import Testing

@testable import ToteCore

/// Table tests for the search box parser (BUILD_PLAN S6). Each row is what
/// the user typed and the query it must give.
@Suite struct SearchQueryParserTests {
  static let cases: [(String, SearchQuery)] = [
    // Empty and blank input: no filter at all.
    ("", SearchQuery()),
    ("   \t ", SearchQuery()),

    // Free text: split on spaces, every word is a term, case kept.
    ("invoice", SearchQuery(terms: ["invoice"])),
    ("  Invoice   Total ", SearchQuery(terms: ["Invoice", "Total"])),
    ("東京 タワー", SearchQuery(terms: ["東京", "タワー"])),
    // An e-mail address is free text: `@` only starts a token at its start.
    ("ana@example.com", SearchQuery(terms: ["ana@example.com"])),

    // Quotes keep spaces inside one term.
    ("\"total due\" march", SearchQuery(terms: ["total due", "march"])),
    // Smart quotes (macOS text fields can swap them in) work the same.
    ("\u{201C}total due\u{201D} march", SearchQuery(terms: ["total due", "march"])),
    ("@\u{201C}Visual Studio\u{201D}", SearchQuery(apps: ["visual studio"])),
    // An open quote runs to the end (the user is still typing).
    ("\"total du", SearchQuery(terms: ["total du"])),
    // Empty quotes are nothing.
    ("\"\" a", SearchQuery(terms: ["a"])),
    // A quoted `@` word is plain text, not a filter.
    ("\"@Finder\"", SearchQuery(terms: ["@Finder"])),

    // @type: a kind name, any case.
    ("@image", SearchQuery(kinds: [.image])),
    ("@IMAGE", SearchQuery(kinds: [.image])),
    ("@text", SearchQuery(kinds: [.text])),
    ("@file", SearchQuery(kinds: [.file])),
    ("@code", SearchQuery(kinds: [.code])),
    ("@json", SearchQuery(kinds: [.json])),
    // Plurals and other spellings.
    ("@images", SearchQuery(kinds: [.image])),
    ("@files", SearchQuery(kinds: [.file])),
    ("@links", SearchQuery(kinds: [.link])),
    ("@url", SearchQuery(kinds: [.link])),
    ("@colour", SearchQuery(kinds: [.color])),
    ("@colors", SearchQuery(kinds: [.color])),
    // Two types: either one.
    ("@image @link", SearchQuery(kinds: [.image, .link])),
    ("@image @images", SearchQuery(kinds: [.image])),

    // @tag: an auto-tag word (audit finding 3), any case. Several must
    // all hold: a clip can have many tags, unlike one kind.
    ("@error", SearchQuery(tags: [.error])),
    ("@Errors", SearchQuery(tags: [.error])),
    ("@stacktrace", SearchQuery(tags: [.stackTrace])),
    ("@stack-trace", SearchQuery(tags: [.stackTrace])),
    ("@output", SearchQuery(tags: [.terminalOutput])),
    ("@terminal-output", SearchQuery(tags: [.terminalOutput])),
    ("@error @stacktrace", SearchQuery(tags: [.error, .stackTrace])),
    ("@error null", SearchQuery(terms: ["null"], tags: [.error])),
    // Tag names that are also kind words stay kinds, as before.
    ("@json", SearchQuery(kinds: [.json])),
    ("@url", SearchQuery(kinds: [.link])),
    // `@terminal` stays an app filter: Terminal is an app users filter by.
    ("@terminal", SearchQuery(apps: ["terminal"])),

    // @app: any other name. Lower-cased, matched loosely by the search.
    ("@Finder", SearchQuery(apps: ["finder"])),
    ("@safari @Notes", SearchQuery(apps: ["safari", "notes"])),
    ("@safari @Safari", SearchQuery(apps: ["safari"])),
    // A quoted app name keeps its spaces.
    ("@\"Visual Studio Code\" fetch", SearchQuery(terms: ["fetch"], apps: ["visual studio code"])),
    ("@\"Visual Stu", SearchQuery(apps: ["visual stu"])),
    // A near-miss of a type name is an app (half-typed `@ima` finds apps).
    ("@ima", SearchQuery(apps: ["ima"])),
    ("@texts2", SearchQuery(apps: ["texts2"])),

    // A lone `@` (half typed) is ignored, not "every app".
    ("@", SearchQuery()),
    ("@ invoice", SearchQuery(terms: ["invoice"])),
    ("@\"\"", SearchQuery()),

    // Everything together, in any order.
    (
      "@Slack error  @code \"stack trace\" @link",
      SearchQuery(terms: ["error", "stack trace"], kinds: [.code, .link], apps: ["slack"])
    ),
  ]

  @Test(arguments: cases)
  func parsesWhatTheUserTyped(input: String, expected: SearchQuery) {
    #expect(SearchQuery.parse(input) == expected)
  }

  /// The category is a chip, not typed text, so it comes in beside the text.
  @Test func theCategoryChipIsKeptBesideTheText() {
    #expect(
      SearchQuery.parse("@image logo", category: 4)
        == SearchQuery(terms: ["logo"], kinds: [.image], category: 4))
    #expect(SearchQuery.parse("", category: 9) == SearchQuery(category: 9))
  }

  @Test func everyKindHasATypeWordThatIsItsOwnName() {
    for kind in ClipKind.allCases {
      #expect(SearchQuery.parse("@\(kind.rawValue)") == SearchQuery(kinds: [kind]))
    }
  }
}
