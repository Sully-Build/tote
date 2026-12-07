import Foundation
import GRDB
import Testing
import os

@testable import ToteCore

/// Search over a seeded store (BUILD_PLAN S6): full text, filters, newest
/// first, pages, and the fallback for 1-2 character terms.
@Suite struct ClipStoreSearchTests {
  let clock = ManualClock()
  let store: ClipStore

  init() throws {
    store = try StoreFixtures.inMemoryStore(clock: clock)
  }

  /// Stores one copy, one second after the one before, so "newest first"
  /// has a fixed order.
  @discardableResult
  private func add(
    _ text: String?, kind: ClipKind = .text, app: String? = "com.apple.TextEdit",
    appName: String? = "TextEdit", ocr: String? = nil, tags: Set<AutoTag> = []
  ) throws -> Clip.ID {
    clock.advance(seconds: 1)
    let data = Data((text ?? "image \(UUID())").utf8)
    let type = PasteboardType(kind == .image ? "public.png" : "public.utf8-plain-text")
    let id = try store.insert(
      NewClip(
        items: [[.init(type: type, data: data)]], kind: kind, text: text, sourceApp: app,
        sourceAppName: appName, tags: tags)
    ).clip.id
    if let ocr { try store.setOCRText(ocr, clipID: id) }
    return id
  }

  private func search(_ text: String, category: ClipCategory.ID? = nil) throws -> [Clip.ID] {
    try store.search(.parse(text, category: category), limit: 100).clips.map(\.id)
  }

  // MARK: free text

  @Test func anEmptyQueryListsEveryClipNewestFirst() throws {
    let old = try add("first")
    let middle = try add("second")
    let new = try add("third")

    #expect(try search("") == [new, middle, old])
  }

  @Test func aTermIsFoundInsideWordsIgnoringCase() throws {
    let hit = try add("Object.defineProperties(target)")
    try add("nothing here")

    #expect(try search("PROPERTI") == [hit])
    #expect(try search("defineproperties") == [hit])
  }

  @Test func everyTermMustBeFoundInTextOrOCRText() throws {
    let both = try add("Invoice for March")
    try add("Invoice for April")
    let split = try add(nil, kind: .image, ocr: "March invoice total")
    let textAndOCR = try add("Invoice scan", ocr: "dated March")

    #expect(try search("invoice march") == [textAndOCR, split, both])
  }

  @Test func ocrTextOfAnImageIsSearched() throws {
    let image = try add(nil, kind: .image, app: "com.apple.screencaptureui", ocr: "Total 4,200")
    try add("Total recall")

    #expect(try search("4,200") == [image])
  }

  @Test func aQuotedTermMatchesOnlyThoseWordsTogether() throws {
    let hit = try add("amount: total due today")
    try add("due: the total")

    #expect(try search("\"total due\"") == [hit])
    #expect(try search("total due").count == 2)
  }

  @Test func japaneseTextIsFoundWithLongAndShortTerms() throws {
    let tokyo = try add("東京タワーに行く")
    let ocr = try add(nil, kind: .image, ocr: "東京駅")
    try add("大阪城")

    // Three characters or more: full-text index.
    #expect(try search("京タワ") == [tokyo])
    // Two characters: the fallback scan, in text and OCR text.
    #expect(try search("東京") == [ocr, tokyo])
    // One character.
    #expect(try search("城").count == 1)
  }

  @Test func oneAndTwoCharacterTermsIgnoreCaseBeyondASCII() throws {
    let cafe = try add("CAFÉ menu")
    let go = try add("go build ./...")
    try add("nothing")

    #expect(try search("fé") == [cafe])
    #expect(try search("GO") == [go])
    #expect(try search("u") == [go, cafe])
  }

  @Test func shortAndLongTermsTogetherMustBothMatch() throws {
    let hit = try add("go build ./cmd/server")
    try add("go test ./...")
    try add("server down")

    #expect(try search("go server") == [hit])
  }

  /// Trigram needs 3 characters, so short terms scan only the newest clips
  /// (and pinned and favourite ones, which the user kept on purpose).
  @Test func shortTermsScanOnlyTheNewestClipsPlusPinnedAndFavourites() throws {
    let pinned = try add("ab pinned")
    let favourite = try add("ab favourite")
    let tooOld = try add("ab too old")
    let recent = try (0..<3).map { try add("ab recent \($0)") }
    try store.setPinned(true, clipID: pinned)
    try store.setFavourite(true, clipID: favourite)

    let short = try store.search(SearchQuery(terms: ["ab"]), limit: 100, shortTermWindow: 3)
    #expect(short.clips.map(\.id) == recent.reversed() + [favourite, pinned])

    // A long term searches the whole history through the index.
    let long = try store.search(SearchQuery(terms: ["ab too"]), limit: 100, shortTermWindow: 3)
    #expect(long.clips.map(\.id) == [tooOld])
  }

  /// The window must bound the work, not only the result: the costly
  /// lower-case match may run only on clips inside the window (or pinned or
  /// favourite), never on the whole history (S6 review round 1, finding 1).
  /// A counting lower-case function shows how many rows were matched.
  @Test func theShortTermMatchRunsOnlyInsideTheWindow() throws {
    let calls = OSAllocatedUnfairLock(initialState: 0)
    let counting = DatabaseFunction("countingLowercase", argumentCount: 1, pure: true) { values in
      calls.withLock { $0 += 1 }
      return String.fromDatabaseValue(values[0])?.lowercased()
    }
    try store.database.write { db in db.add(function: counting) }
    let pinned = try add("zz pinned")
    let favourite = try add("zz favourite")
    try store.setPinned(true, clipID: pinned)
    try store.setFavourite(true, clipID: favourite)
    for index in 0..<40 { try add("no match \(index)", ocr: "nothing \(index)") }
    let window = 3
    // Each clip checked costs at most 2 calls (text and OCR text).
    let bound = 2 * (window + 2)

    let short = try store.search(
      SearchQuery(terms: ["zz"]), limit: 100, shortTermWindow: window,
      lowercaseFunction: "countingLowercase")
    #expect(short.clips.map(\.id) == [favourite, pinned])
    #expect(calls.withLock { $0 } <= bound)

    // With a long term, the index picks the rows; only those are matched.
    calls.withLock { $0 = 0 }
    let mixed = try store.search(
      SearchQuery(terms: ["zz", "pinned"]), limit: 100, shortTermWindow: window,
      lowercaseFunction: "countingLowercase")
    #expect(mixed.clips.map(\.id) == [pinned])
    #expect(calls.withLock { $0 } <= 2)
  }

  @Test func searchCharactersAreTakenLiterally() throws {
    let quote = try add("she said \"hi\" OR bye")
    let star = try add("SELECT * FROM t")
    let percent = try add("100% done_now")
    try add("hi or bye")

    #expect(
      try store.search(SearchQuery(terms: ["\"hi\" OR"]), limit: 9).clips.map(\.id) == [quote])
    #expect(try search("*") == [star])
    #expect(try search("NEAR(") == [])
    #expect(try search("%") == [percent])
    #expect(try search("e_n") == [percent])
  }

  // MARK: filters

  @Test func aTypeFilterKeepsOnlyThatKind() throws {
    let link = try add("https://example.com/invoice", kind: .link)
    let image = try add(nil, kind: .image, ocr: "invoice")
    try add("invoice text")

    #expect(try search("@link") == [link])
    #expect(try search("@image @link") == [image, link])
    #expect(try search("@image invoice") == [image])
  }

  @Test func anAppFilterMatchesTheAppNameOrBundleID() throws {
    let safari = try add("page", app: "com.apple.Safari", appName: "Safari")
    let code = try add("let x", app: "com.microsoft.VSCode", appName: "Visual Studio Code")
    let unknown = try add("no app", app: nil, appName: nil)
    let bundleOnly = try add("from marker", app: "com.apple.Safari", appName: nil)

    #expect(try search("@safari") == [bundleOnly, safari])
    #expect(try search("@vscode") == [code])
    #expect(try search("@\"visual studio\"") == [code])
    #expect(try search("@saf @vscode") == [bundleOnly, code, safari])
    #expect(try search("@nothing").isEmpty)
    #expect(try search("").contains(unknown))
  }

  @Test func anAppNameBeyondASCIIIsMatchedIgnoringCase() throws {
    let hit = try add("x", app: "jp.example.app", appName: "Éditeur")
    try add("y", app: "com.example.other", appName: "Other")

    #expect(try search("@éditeur") == [hit])
  }

  @Test func aCategoryKeepsOnlyItsClips() throws {
    let colours = try store.createCategory(name: "Brand")
    let red = try add("#ff0000", kind: .color)
    try add("#00ff00", kind: .color)
    let note = try add("red note")
    try store.add(clipID: red, to: colours.id)
    try store.add(clipID: note, to: colours.id)

    #expect(try search("", category: colours.id) == [note, red])
    #expect(try search("@color", category: colours.id) == [red])
  }

  @Test func filtersAndTermsAllApplyTogether() throws {
    let hit = try add("fetch(url)", kind: .code, app: "com.microsoft.VSCode", appName: "Code")
    try add("fetch(url)", kind: .code, app: "com.apple.dt.Xcode", appName: "Xcode")
    try add("fetch me a coffee", app: "com.microsoft.VSCode", appName: "Code")
    try add("let y = 1", kind: .code, app: "com.microsoft.VSCode", appName: "Code")

    #expect(try search("@vscode @code fetch") == [hit])
  }

  // MARK: tags

  /// Audit finding 3: the auto-tags stored with a clip are searchable.
  @Test func aTagFilterKeepsOnlyClipsWithThatTag() throws {
    let error = try add("TypeError: x is undefined", tags: [.error])
    let trace = try add("Traceback (most recent call last)", tags: [.error, .stackTrace])
    try add("error handling notes")
    let shell = try add("$ ls -la", tags: [.terminalOutput])

    #expect(try search("@error") == [trace, error])
    #expect(try search("@stacktrace") == [trace])
    #expect(try search("@output") == [shell])
  }

  @Test func everyTagFilterMustHoldWithTheRestOfTheQuery() throws {
    try add("TypeError: x is undefined", tags: [.error])
    let trace = try add("Traceback: x failed", tags: [.error, .stackTrace])
    let other = try add("Traceback: y failed", tags: [.error, .stackTrace])

    #expect(try search("@error @stacktrace") == [other, trace])
    #expect(try search("@error @stacktrace x") == [trace])
    #expect(try search("@error @output").isEmpty)
  }

  // MARK: pages

  /// The favourites chip (S10): only clips marked favourite, with every
  /// other part of the query still applied.
  @Test func theFavouritesChipKeepsOnlyFavourites() throws {
    let plain = try add("invoice one")
    let starred = try add("invoice two")
    let starredOther = try add("receipt")
    try store.setFavourite(true, clipID: starred)
    try store.setFavourite(true, clipID: starredOther)

    var query = SearchQuery.parse("invoice")
    query.favouritesOnly = true
    #expect(try store.search(query, limit: 9).clips.map(\.id) == [starred])
    query.terms = []
    #expect(try store.search(query, limit: 9).clips.map(\.id) == [starredOther, starred])
    query.favouritesOnly = false
    #expect(try store.search(query, limit: 9).clips.map(\.id) == [starredOther, starred, plain])
  }

  /// The screenshots chip (S10): image clips that macOS's screenshot tool
  /// put on the clipboard. An image from another app is not a screenshot,
  /// and a text clip from the screenshot tool is not one either.
  @Test func theScreenshotsChipKeepsOnlyScreenshotImages() throws {
    let shot = try add(
      nil, kind: .image, app: "com.apple.screencaptureui", appName: "screencaptureui")
    try add(nil, kind: .image, app: "com.apple.Preview", appName: "Preview")
    try add(
      "not an image", kind: .text, app: "com.apple.screencaptureui", appName: "screencaptureui")
    let launcherShot = try add(
      nil, kind: .image, app: "com.apple.screenshot.launcher", appName: "Screenshot")

    // A screenshot from the screenshot folder (S14) is marked as one, from
    // whatever app S14 names.
    clock.advance(seconds: 1)
    let folderShot = try store.insert(
      NewClip(
        items: [[.init(type: PasteboardType("public.png"), data: Data("folder shot".utf8))]],
        kind: .image, text: nil, sourceApp: "com.example.other", isScreenshot: true)
    ).clip.id

    var query = SearchQuery()
    query.screenshotsOnly = true
    #expect(try store.search(query, limit: 9).clips.map(\.id) == [folderShot, launcherShot, shot])
  }

  @Test func pagesFollowOnWithNoGapAndNoRepeat() throws {
    let ids = try (0..<5).map { try add("clip \($0)") }

    let first = try store.search(SearchQuery(), limit: 2)
    let second = try store.search(SearchQuery(), limit: 2, after: first.next)
    let third = try store.search(SearchQuery(), limit: 2, after: second.next)

    #expect(first.clips.map(\.id) == [ids[4], ids[3]])
    #expect(second.clips.map(\.id) == [ids[2], ids[1]])
    #expect(third.clips.map(\.id) == [ids[0]])
    #expect(third.next == nil)
  }

  @Test func aFullLastPageSaysThereIsNoMore() throws {
    try add("one")
    try add("two")

    let page = try store.search(SearchQuery(), limit: 2)

    #expect(page.clips.count == 2)
    #expect(page.next == nil)
  }

  @Test func clipsCopiedAtTheSameMomentPageInAFixedOrder() throws {
    let ids = try (0..<3).map { _ in
      try store.insert(StoreFixtures.text("same moment \(UUID())")).clip.id
    }

    let first = try store.search(SearchQuery(), limit: 2)
    let second = try store.search(SearchQuery(), limit: 2, after: first.next)

    #expect(first.clips.map(\.id) + second.clips.map(\.id) == ids.reversed())
  }

  /// A clip copied again while the user pages moves to the top; the next
  /// page must not show it a second time.
  @Test func aRepeatCopyBetweenPagesIsNotShownTwice() throws {
    let ids = try (0..<4).map { try add("clip \($0)") }
    let first = try store.search(SearchQuery(), limit: 2)
    clock.advance(seconds: 1)
    try store.insert(StoreFixtures.text("clip 0"))

    let second = try store.search(SearchQuery(), limit: 2, after: first.next)

    #expect(first.clips.map(\.id) == [ids[3], ids[2]])
    #expect(second.clips.map(\.id) == [ids[1]])
  }

  @Test func pagesWorkWithTermsAndFilters() throws {
    let hits = try (0..<3).map { try add("invoice \($0)", kind: .text) }
    try add("invoice link", kind: .link)

    let first = try store.search(.parse("@text invoice"), limit: 2)
    let second = try store.search(.parse("@text invoice"), limit: 2, after: first.next)

    #expect(first.clips.map(\.id) + second.clips.map(\.id) == hits.reversed())
    #expect(second.next == nil)
  }

  @Test func aZeroLimitGivesAnEmptyPage() throws {
    try add("one")

    let page = try store.search(SearchQuery(), limit: 0)

    #expect(page.clips.isEmpty)
    #expect(page.next == nil)
  }
}
