import Foundation
import Testing

@testable import ToteCore

/// Drops into the notch (item R2a): what a drag carries becomes one clip
/// through the same rules, detection and store as a copy, and never touches
/// the clipboard. Every system part is a fake: no test reads a real drag,
/// the real clipboard or the file system.
@MainActor @Suite struct DropIntakeTests {
  nonisolated static let textEdit = SourceApp(bundleID: "com.apple.TextEdit", name: "TextEdit")

  nonisolated static let mb = 1024 * 1024

  // MARK: kinds

  @Test func aDroppedTextBecomesATextClipFromTheGivenApp() throws {
    let rig = try DropRig()
    rig.applySettings()

    let outcome = rig.drop(FakeDrop(item: [(.plainText, Data(utf8: "hello there"))]))

    let clip = try #require(try rig.clips().first)
    #expect(outcome == .stored(clip.id))
    #expect(try rig.clips().count == 1)
    #expect(clip.kind == .text)
    #expect(clip.text == "hello there")
    #expect(clip.sourceApp == "com.apple.TextEdit")
    #expect(clip.sourceAppName == "TextEdit")
    #expect(rig.pipelineRig.lastEvent == .stored(clip.id, isNew: true))
    #expect(rig.pipelineRig.changes > 0)
  }

  struct KindCase: Sendable, CustomTestStringConvertible {
    var name: String
    var items: [[(PasteboardType, String)]]
    var kind: ClipKind
    var text: String?
    var tags: Set<AutoTag> = []
    /// The types the clip keeps, per item.
    var kept: [[PasteboardType]]
    var testDescription: String { name }
  }

  /// One drop, one clip of the matching kind (R2 decision 2). Text gets the
  /// same detection as a copied text (S5). Only the kind's types are kept.
  @Test(arguments: [
    KindCase(
      name: "plain text", items: [[(.plainText, "notes for later")]], kind: .text,
      text: "notes for later", kept: [[.plainText]]),
    KindCase(
      name: "rich text keeps plain, RTF and HTML, not the web archive",
      items: [
        [
          (.webArchive, "archive"), (.rtf, "{\\rtf1 hi}"), (.html, "<b>hi</b>"),
          (.plainText, "hi"),
        ]
      ], kind: .text, text: "hi", kept: [[.rtf, .html, .plainText]]),
    KindCase(
      name: "a link",
      items: [[(.url, "https://example.com/a"), (.plainText, "https://example.com/a")]],
      kind: .link, text: "https://example.com/a", tags: [.url], kept: [[.url, .plainText]]),
    KindCase(
      name: "a colour", items: [[(.plainText, "#E07A5F")]], kind: .color, text: "#E07A5F",
      tags: [.color], kept: [[.plainText]]),
    KindCase(
      name: "JSON", items: [[(.plainText, "{\"a\": [1, 2]}")]], kind: .json,
      text: "{\"a\": [1, 2]}", tags: [.json], kept: [[.plainText]]),
    KindCase(
      name: "an image", items: [[(.png, "PNGDATA")]], kind: .image, text: nil, kept: [[.png]]),
    KindCase(
      name: "a web image keeps its image types, not its link",
      items: [[(.tiff, "TIFF"), (.png, "PNG"), (.url, "https://example.com/cat.png")]],
      kind: .image, text: nil, kept: [[.tiff, .png]]),
    KindCase(
      name: "two Finder files are one file clip of two links",
      items: [
        [(.fileURL, "file:///Users/test/a.pdf"), (.plainText, "a.pdf")],
        [(.fileURL, "file:///Users/test/My%20Notes.txt"), (.plainText, "My Notes.txt")],
      ], kind: .file, text: nil, kept: [[.fileURL], [.fileURL]]),
    KindCase(
      name: "a folder", items: [[(.fileURL, "file:///Users/test/Projects/")]], kind: .file,
      text: nil, kept: [[.fileURL]]),
  ])
  func eachKind(_ row: KindCase) throws {
    let rig = try DropRig()
    rig.applySettings()
    let drop = FakeDrop(row.items.map { item in item.map { ($0.0, Data(utf8: $0.1)) } })

    let outcome = rig.drop(drop)

    let clip = try #require(try rig.clips().first)
    #expect(outcome == .stored(clip.id))
    #expect(try rig.clips().count == 1)
    #expect(clip.kind == row.kind)
    #expect(clip.text == row.text)
    #expect(try rig.store.tags(of: clip.id) == row.tags)
    #expect(try rig.types(of: clip) == row.kept)
    // Each kept type read once; nothing else read but the type list.
    #expect(drop.dataReads == row.kept.flatMap(\.self))
  }

  /// A dropped file is a link to its path, byte for byte as Finder gives
  /// it (R2 decision 1), so the same file copied in Finder and dropped is
  /// one clip. No file is read or copied.
  @Test func aDroppedFileIsKeptAsItsPathOnly() throws {
    let rig = try DropRig()
    rig.applySettings()
    let link = Data(utf8: "file:///Users/test/Big%20Movie.mov")

    rig.drop(FakeDrop(item: [(.fileURL, link)]))
    rig.pasteboard.copy([(.fileURL, link)])
    rig.pipelineRig.poll()

    let clip = try #require(try rig.clips().first)
    #expect(try rig.clips().count == 1)
    #expect(try rig.data(of: clip, type: .fileURL) == [link])
    #expect(rig.files.asked.isEmpty)
  }

  /// Finder can drag file reference URLs; they name no path, so they are
  /// turned into the path URL first.
  @Test func aFileReferenceIsSavedAsThePathItNames() throws {
    let rig = try DropRig()
    rig.applySettings()
    rig.files.paths["file:///.file/id=6571367.2773272/"] = URL(
      fileURLWithPath: "/Users/test/Report final.pdf", isDirectory: false)

    let outcome = rig.drop(
      FakeDrop(item: [(.fileURL, Data(utf8: "file:///.file/id=6571367.2773272/"))]))

    let clip = try #require(try rig.clips().first)
    #expect(outcome == .stored(clip.id))
    #expect(clip.kind == .file)
    #expect(
      try rig.data(of: clip, type: .fileURL)
        == [Data(utf8: "file:///Users/test/Report%20final.pdf")])
  }

  struct BadLinkCase: Sendable, CustomTestStringConvertible {
    var name: String
    var link: String
    var testDescription: String { name }
  }

  /// A link that names no file is left out; a drop of only such links
  /// stores nothing.
  @Test(arguments: [
    BadLinkCase(name: "a file reference whose file is gone", link: "file:///.file/id=1.2/"),
    BadLinkCase(name: "a web URL under the file type", link: "https://example.com/a.pdf"),
    BadLinkCase(name: "not a URL", link: "%%%"),
    BadLinkCase(name: "empty", link: ""),
  ])
  func aLinkThatNamesNoFileIsLeftOut(_ row: BadLinkCase) throws {
    let rig = try DropRig()
    rig.applySettings()

    let outcome = rig.drop(FakeDrop(item: [(.fileURL, Data(utf8: row.link))]))

    #expect(outcome == .skipped(.nothingToStore))
    #expect(try rig.clips().isEmpty)
  }

  @Test func aGoodFileNextToAGoneOneIsKept() throws {
    let rig = try DropRig()
    rig.applySettings()

    rig.drop(
      FakeDrop([
        [(.fileURL, Data(utf8: "file:///.file/id=1.2/"))],
        [(.fileURL, Data(utf8: "file:///Users/test/b.txt"))],
      ]))

    let clip = try #require(try rig.clips().first)
    #expect(try rig.types(of: clip) == [[.fileURL]])
    #expect(try rig.data(of: clip, type: .fileURL) == [Data(utf8: "file:///Users/test/b.txt")])
  }

  /// Images go to the OCR queue like copied images (W2).
  @Test func aDroppedImageWaitsForOCR() throws {
    let ocr = CountingOCRQueue()
    let rig = try DropRig(ocr: ocr)
    rig.applySettings()
    let drainsBefore = ocr.drains

    rig.drop(FakeDrop(item: [(.png, Data([0x89, 0x50, 0x4E, 0x47]))]))

    let clip = try #require(try rig.clips().first)
    #expect(clip.kind == .image)
    #expect(clip.ocrState == .pending)
    #expect(ocr.drains == drainsBefore + 1)
  }

  // MARK: mixed payloads

  struct MixedCase: Sendable, CustomTestStringConvertible {
    var name: String
    var items: [[PasteboardType]]
    var kind: DropKind?
    var testDescription: String { name }
  }

  /// One rule picks the kind of a mixed drag, before any content is read:
  /// files win over everything; between an image and text, the type listed
  /// first wins (S5's order rule).
  @Test(arguments: [
    MixedCase(name: "files and text", items: [[.plainText, .fileURL]], kind: .files),
    MixedCase(
      name: "text item, then a file item", items: [[.plainText], [.fileURL]], kind: .files),
    MixedCase(name: "a file with its icon image", items: [[.fileURL, .tiff]], kind: .files),
    MixedCase(name: "image listed first", items: [[.png, .plainText]], kind: .image),
    MixedCase(name: "rich text with a picture of itself", items: [[.rtf, .tiff]], kind: .text),
    MixedCase(name: "only text", items: [[.html, .plainText]], kind: .text),
    MixedCase(name: "nothing Tote keeps", items: [[.webArchive, .promisedFileURL]], kind: nil),
    MixedCase(name: "no items", items: [], kind: nil),
  ])
  func theKindOfAMixedDrag(_ row: MixedCase) {
    #expect(DropIntake.kind(of: row.items) == row.kind)
  }

  /// A file promise is never read either: reading one makes the source app
  /// write a file.
  @Test func filesPlusTextMakesAFileClipAndNeverReadsTheTextOrAPromise() throws {
    let rig = try DropRig()
    rig.applySettings()
    let drop = FakeDrop([
      [
        (.plainText, Data(utf8: "a caption")), (.fileURL, Data(utf8: "file:///Users/test/a.png")),
        (.promisedFileURL, Data(utf8: "file:///tmp/x")),
      ],
      [(.plainText, Data(utf8: "more text"))],
    ])

    rig.drop(drop)

    let clip = try #require(try rig.clips().first)
    #expect(clip.kind == .file)
    #expect(clip.text == nil)
    #expect(try rig.types(of: clip) == [[.fileURL]])
    #expect(drop.dataReads == [.fileURL])
  }

  // MARK: rules

  struct RuleCase: Sendable, CustomTestStringConvertible {
    var name: String
    var settings: @Sendable (inout ToteProtocol.Settings) -> Void = { _ in }
    var items: [[(PasteboardType, String)]] = [[(.plainText, "hello")]]
    var app: SourceApp? = DropIntakeTests.textEdit
    var reason: DropSkipReason
    /// Data reads the drop may make before it is refused.
    var reads: [PasteboardType] = []
    var testDescription: String { name }
  }

  /// The same rules as a copy (lead decision): each refuses the drop, says
  /// why with no content, and stores nothing. The checks that need no
  /// content run before any content is read.
  @Test(arguments: [
    RuleCase(
      name: "paused", settings: { $0.paused = true }, reason: .rule(.paused)),
    RuleCase(
      name: "concealed (rule 6)",
      items: [[(.plainText, "pw"), (.concealed, ""), (.source, "com.example.app")]],
      reason: .rule(.sensitiveType(PasteboardType.concealed.rawValue))),
    RuleCase(
      name: "transient (rule 6)",
      items: [[(.transient, ""), (.plainText, "dictated"), (.source, "com.example.app")]],
      reason: .rule(.sensitiveType(PasteboardType.transient.rawValue))),
    RuleCase(
      name: "auto-generated (rule 6)",
      items: [[(.plainText, "x"), (.source, "com.example.app")], [(.autoGenerated, "")]],
      reason: .rule(.sensitiveType(PasteboardType.autoGenerated.rawValue))),
    RuleCase(
      name: "a password manager's type",
      items: [[(.plainText, "pw"), (PasteboardType("com.agilebits.onepassword"), "")]],
      reason: .rule(.sensitiveType("com.agilebits.onepassword"))),
    RuleCase(
      name: "a type the user skips", settings: { $0.skippedTypes = ["public.rtf"] },
      items: [[(.rtf, "{\\rtf1 hi}"), (.plainText, "hi")]],
      reason: .rule(.skippedType("public.rtf"))),
    RuleCase(
      name: "a type the user skips, not of the kind read",
      settings: { $0.skippedTypes = ["com.apple.webarchive"] },
      items: [[(.webArchive, "a"), (.plainText, "hi")]],
      reason: .rule(.skippedType("com.apple.webarchive"))),
    RuleCase(
      name: "an ignored app", settings: { $0.ignoredApps = ["com.apple.TextEdit"] },
      reason: .rule(.ignoredApp("com.apple.textedit"))),
    RuleCase(
      name: "an ignored app named by the drag's marker",
      settings: { $0.ignoredApps = ["com.example.vault"] },
      items: [[(.plainText, "hi"), (.source, "com.example.vault")]],
      reason: .rule(.ignoredApp("com.example.vault")), reads: [.source]),
    RuleCase(
      name: "too large", settings: { $0.maxItemSizeMB = 1 },
      items: [[(.plainText, String(repeating: "a", count: 1_000_001))]],
      reason: .rule(.tooLarge(byteCount: 1_000_001, limit: 1_000_000)),
      reads: [.plainText]),
    RuleCase(
      name: "a card number", items: [[(.plainText, "card 4111 1111 1111 1111 exp 12/30")]],
      reason: .rule(.sensitiveContent(.cardNumber)), reads: [.plainText]),
    RuleCase(
      name: "a private key in rich text's plain part",
      items: [
        [
          (.rtf, "{\\rtf1 key}"),
          (
            .plainText,
            "-----BEGIN RSA PRIVATE KEY-----\nMIIEowIBAAKCAQEA\n-----END RSA PRIVATE KEY-----"
          ),
        ]
      ],
      reason: .rule(.sensitiveContent(.privateKey)), reads: [.rtf, .plainText]),
    RuleCase(
      name: "Tote's own write", items: [[(.plainText, "hi"), (.toteOwnWrite, "")]],
      reason: .ownWrite),
  ])
  func eachRuleThatSkips(_ row: RuleCase) throws {
    let rig = try DropRig()
    rig.applySettings(row.settings)
    let drop = FakeDrop(row.items.map { item in item.map { ($0.0, Data(utf8: $0.1)) } })

    let outcome = rig.drop(drop, from: row.app)

    #expect(outcome == .skipped(row.reason))
    #expect(try rig.clips().isEmpty)
    #expect(drop.dataReads == row.reads)
    if case .rule(let rule) = row.reason {
      #expect(rig.pipelineRig.lastEvent == .skippedByRules(rule))
    }
  }

  /// The ignore list applies only when the app is known; with no app, the
  /// drop is stored without one.
  @Test func aDropFromAnUnknownAppIsStoredWithoutAnApp() throws {
    let rig = try DropRig()
    rig.applySettings { $0.ignoredApps = ["com.apple.TextEdit"] }

    let outcome = rig.drop(FakeDrop(item: [(.plainText, Data(utf8: "hi"))]), from: nil)

    let clip = try #require(try rig.clips().first)
    #expect(outcome == .stored(clip.id))
    #expect(clip.sourceApp == nil)
  }

  /// The drag's own marker is exact; the caller's app is a guess. So the
  /// marker wins, as it does for a copy (S3).
  @Test func theDragsSourceMarkerWinsOverTheGivenApp() throws {
    let rig = try DropRig()
    rig.applySettings { $0.ignoredApps = ["com.apple.TextEdit"] }

    rig.drop(
      FakeDrop(item: [
        (.plainText, Data(utf8: "hi")), (.source, Data(utf8: " com.example.notes\n")),
      ]))

    let clip = try #require(try rig.clips().first)
    #expect(clip.sourceApp == "com.example.notes")
    #expect(try rig.types(of: clip) == [[.plainText]])
  }

  /// A drop while paused stores nothing and reads nothing, not even the
  /// source marker.
  @Test func aPausedToteReadsNothingButTheTypeList() throws {
    let rig = try DropRig()
    rig.applySettings { $0.paused = true }
    let drop = FakeDrop(item: [(.plainText, Data(utf8: "hi")), (.source, Data(utf8: "a.b"))])

    #expect(rig.drop(drop) == .skipped(.rule(.paused)))
    #expect(drop.typeReads == 1)
    #expect(drop.dataReads.isEmpty)
  }

  /// Nothing is stored before the host's settings (W1): the rules are not
  /// known yet. Nothing is read either.
  @Test func beforeTheHostSettingsNothingIsReadOrStored() throws {
    let rig = try DropRig()
    let drop = FakeDrop(item: [(.plainText, Data(utf8: "hi"))])

    let outcome = rig.drop(drop)

    #expect(outcome == .notReady)
    #expect(drop.typeReads == 0)
    #expect(drop.dataReads.isEmpty)
    #expect(try rig.clips().isEmpty)
  }

  // MARK: empty and unreadable

  struct EmptyCase: Sendable, CustomTestStringConvertible {
    var name: String
    var items: [[(PasteboardType, String?)]]
    var reason: DropSkipReason
    var reads: [PasteboardType]
    var testDescription: String { name }
  }

  @Test(arguments: [
    EmptyCase(name: "no items", items: [], reason: .nothingToStore, reads: []),
    EmptyCase(name: "items with no types", items: [[], []], reason: .nothingToStore, reads: []),
    EmptyCase(
      name: "only types Tote does not keep",
      items: [[(.webArchive, "a"), (.promisedFileURL, "file:///tmp/x")]], reason: .nothingToStore,
      reads: []),
    EmptyCase(
      name: "every read fails", items: [[(.plainText, nil), (.rtf, nil)]], reason: .nothingToStore,
      reads: [.plainText, .rtf]),
  ])
  func anEmptyDropStoresNothing(_ row: EmptyCase) throws {
    let rig = try DropRig()
    rig.applySettings()
    let drop = FakeDrop(row.items.map { item in item.map { ($0.0, $0.1.map { Data(utf8: $0) }) } })

    #expect(rig.drop(drop) == .skipped(row.reason))
    #expect(drop.dataReads == row.reads)
    #expect(try rig.clips().isEmpty)
  }

  @Test func aDragThatDoesNotAnswerIsUnreadable() throws {
    let rig = try DropRig()
    rig.applySettings()
    let drop = FakeDrop(item: [(.plainText, Data(utf8: "hi"))])
    drop.denyTypes = true

    #expect(rig.drop(drop) == .skipped(.unreadable))
    #expect(drop.dataReads.isEmpty)
    #expect(try rig.clips().isEmpty)
  }

  // MARK: history only

  /// A drop adds to history only (R2 decision 4): the clipboard is not
  /// written or read, and the next poll finds no change.
  @Test func aDropNeverTouchesTheClipboard() throws {
    let rig = try DropRig()
    rig.applySettings()
    let countBefore = rig.pasteboard.changeCount

    rig.drop(FakeDrop(item: [(.plainText, Data(utf8: "hi"))]))
    rig.pipelineRig.poll()

    #expect(rig.pasteboard.changeCount == countBefore)
    #expect(rig.pasteboard.contentCalls == 0)
    #expect(try rig.clips().count == 1)
  }

  @Test func theSameTextDroppedTwiceIsOneClip() throws {
    let rig = try DropRig()
    rig.applySettings()

    let first = rig.drop(FakeDrop(item: [(.plainText, Data(utf8: "again"))]))
    let second = rig.drop(FakeDrop(item: [(.plainText, Data(utf8: "again"))]))

    let clip = try #require(try rig.clips().first)
    #expect(try rig.clips().count == 1)
    #expect(first == .stored(clip.id))
    #expect(second == .stored(clip.id))
  }

  /// The drop is read at once, on the main actor, while the drag still
  /// holds its data; the store runs on the worker, and `done` only after.
  @Test func theDropIsReadAtOnceAndStoredOnTheWorker() throws {
    let worker = HeldWorker()
    let rig = try DropRig(worker: worker)
    rig.applySettings()
    worker.runAll()
    let drop = FakeDrop(item: [(.plainText, Data(utf8: "later"))])

    #expect(rig.drop(drop) == nil)

    #expect(rig.accepted == [true])
    #expect(drop.dataReads == [.plainText])
    #expect(rig.outcomes.isEmpty)
    #expect(try rig.clips().isEmpty)
    worker.runAll()
    let clip = try #require(try rig.clips().first)
    #expect(rig.outcomes == [.stored(clip.id)])
  }

  @Test func aRefusedDropAnswersAtOnce() throws {
    let rig = try DropRig(worker: HeldWorker())
    rig.applySettings { $0.paused = true }

    let outcome = rig.drop(FakeDrop(item: [(.plainText, Data(utf8: "x"))]))

    #expect(outcome == .skipped(.rule(.paused)))
    #expect(rig.accepted == [false])
  }

  @Test func aStoredDropWasAccepted() throws {
    let rig = try DropRig()
    rig.applySettings()

    rig.drop(FakeDrop(item: [(.plainText, Data(utf8: "x"))]))

    #expect(rig.accepted == [true])
  }

  // MARK: refusal before the drop

  struct RefusalCase: Sendable, CustomTestStringConvertible {
    var name: String
    var ready = true
    var settings: @Sendable (inout ToteProtocol.Settings) -> Void = { _ in }
    var types: [[PasteboardType]] = [[.plainText]]
    var app: SourceApp? = DropIntakeTests.textEdit
    var outcome: DropOutcome?
    var testDescription: String { name }
  }

  /// What the drop target can ask on drag enter, from the type list alone.
  @Test(arguments: [
    RefusalCase(name: "before the settings", ready: false, outcome: .notReady),
    RefusalCase(name: "a text drag", outcome: nil),
    RefusalCase(name: "a file drag", types: [[.fileURL], [.fileURL]], outcome: nil),
    RefusalCase(name: "paused", settings: { $0.paused = true }, outcome: .skipped(.rule(.paused))),
    RefusalCase(
      name: "concealed", types: [[.plainText, .concealed]],
      outcome: .skipped(.rule(.sensitiveType(PasteboardType.concealed.rawValue)))),
    RefusalCase(
      name: "an ignored app", settings: { $0.ignoredApps = ["com.apple.textedit"] },
      outcome: .skipped(.rule(.ignoredApp("com.apple.textedit")))),
    RefusalCase(
      name: "an unknown app is not ignored", settings: { $0.ignoredApps = ["com.apple.textedit"] },
      app: nil, outcome: nil),
    RefusalCase(
      name: "nothing Tote keeps", types: [[.webArchive]], outcome: .skipped(.nothingToStore)),
    RefusalCase(
      name: "own write", types: [[.plainText, .toteOwnWrite]], outcome: .skipped(.ownWrite)),
  ])
  func theRefusalBeforeADrop(_ row: RefusalCase) throws {
    let rig = try DropRig()
    if row.ready { rig.applySettings(row.settings) }

    #expect(
      rig.pipelineRig.pipeline.dropRefusal(types: row.types, sourceApp: row.app) == row.outcome)
  }

  // MARK: worst case

  /// A huge text drag. The read runs on the main actor inside the drop
  /// (the worker does the rest, which `CapturePipelineSpeedTests` times for
  /// 10 MB), so the read is what must stay fast: each kept type is read
  /// once and only once, and a type of another kind is never read. The
  /// whole suite, this test included, ran in about 0.2 s in a debug build;
  /// the budget is the floor, 250 ms, and the read is a small part of that.
  @Test func aHugeTextDropReadsOnlyWhatItKeeps() throws {
    let worker = HeldWorker()
    let rig = try DropRig(worker: worker)
    rig.applySettings()
    worker.runAll()
    let text = String(repeating: "word ", count: 8 * Self.mb / 5)
    let drop = FakeDrop(item: [
      (.webArchive, Data(count: 32 * Self.mb)),
      (.plainText, Data(utf8: text)),
      (.rtf, Data(utf8: "{\\rtf1 " + text + "}")),
      (.html, Data(utf8: "<p>" + text + "</p>")),
    ])

    expectWithinBudget(.milliseconds(250)) { rig.drop(drop) }

    #expect(rig.accepted == [true])
    #expect(worker.count == 1)
    #expect(drop.dataReads == [.plainText, .rtf, .html])
    #expect(drop.bytesRead == 3 * text.utf8.count + 7 + 1 + 3 + 4)
  }

  /// Over the size limit, reading stops at the first read that passes it:
  /// the rest of a huge drag is never read.
  @Test func aHugeTextDropOverTheLimitStopsReadingAtTheLimit() throws {
    let rig = try DropRig()
    rig.applySettings { $0.maxItemSizeMB = 1 }
    let drop = FakeDrop(item: [
      (.plainText, Data(count: 8 * Self.mb)),
      (.rtf, Data(count: 8 * Self.mb)),
      (.html, Data(count: 8 * Self.mb)),
    ])

    let outcome = expectWithinBudget(.milliseconds(250)) { rig.drop(drop) }

    #expect(outcome == .skipped(.rule(.tooLarge(byteCount: 8 * Self.mb, limit: 1_000_000))))
    #expect(drop.dataReads == [.plainText])
    #expect(drop.bytesRead == 8 * Self.mb)
    #expect(try rig.clips().isEmpty)
  }

  /// Many small items over the limit: reading stops part way, not after
  /// the last item.
  @Test func manyItemsOverTheLimitStopPartWay() throws {
    let rig = try DropRig()
    rig.applySettings { $0.maxItemSizeMB = 1 }
    let item: FakeDrop.Item = [(.plainText, Data(count: 300 * 1024))]
    let drop = FakeDrop(Array(repeating: item, count: 100))

    #expect(
      rig.drop(drop)
        == .skipped(.rule(.tooLarge(byteCount: 4 * 300 * 1024, limit: 1_000_000))))
    #expect(drop.dataReads.count == 4)
  }
}

/// A pipeline with every system part faked, and a way to drop.
@MainActor final class DropRig {
  let pipelineRig: PipelineRig
  let files = FakeFileReferences()
  /// Every outcome `takeDrop` handed to its `done`, in order.
  private(set) var outcomes: [DropOutcome] = []
  /// What each `takeDrop` returned, in order.
  private(set) var accepted: [Bool] = []

  init(worker: any PipelineWorker = ImmediateWorker(), ocr: (any OCRQueue)? = nil) throws {
    pipelineRig = try PipelineRig.inMemory(worker: worker, ocr: ocr)
  }

  func applySettings(_ change: (inout ToteProtocol.Settings) -> Void = { _ in }) {
    pipelineRig.pipeline.apply(pipelineRig.settings(change))
  }

  var store: ClipStore { pipelineRig.store }
  var pasteboard: FakePasteboard { pipelineRig.pasteboard }

  func clips() throws -> [Clip] { try store.recentClips(limit: 100) }

  /// Drops `drop` and returns the outcome `done` got. With the default
  /// `ImmediateWorker`, `done` runs before `takeDrop` returns.
  @discardableResult
  func drop(_ drop: any DropSource, from app: SourceApp? = DropIntakeTests.textEdit) -> DropOutcome?
  {
    let before = outcomes.count
    accepted.append(
      pipelineRig.pipeline.takeDrop(drop, sourceApp: app, files: files) { [unowned self] in
        outcomes.append($0)
      })
    return outcomes.count > before ? outcomes.last : nil
  }

  func types(of clip: Clip) throws -> [[PasteboardType]] {
    var items: [[PasteboardType]] = []
    var last: Int?
    for representation in try store.representations(clipID: clip.id) {
      if representation.item != last {
        items.append([])
        last = representation.item
      }
      items[items.count - 1].append(representation.type)
    }
    return items
  }

  func data(of clip: Clip, type: PasteboardType) throws -> [Data] {
    try store.representations(clipID: clip.id).filter { $0.type == type }.map {
      try store.data(of: $0)
    }
  }
}
