import CoreGraphics
import Foundation
import Testing

@testable import ToteCore

/// Item R2b: a drag near the notch opens it as a drop target; a drop goes
/// through R2a's seam; after a stored drop the shelf stays open with the new
/// card first and selected; a refused drop shows the refused look. The real
/// pipeline, store, shelf and notch model, with every system part faked: no
/// test reads a real drag, the clipboard, the screen or the mouse.
@MainActor @Suite struct NotchDropsTests {
  nonisolated static let laptop = ScreenFixtures.macBookPro14
  nonisolated static let external = ScreenFixtures.external27

  /// Laptop notch closed body: x 664..848, y 950..982. Open shelf: x
  /// 378..1134, y 682..982. External pill: x 2712..2872, y 1418..1438.
  nonisolated static let farOnLaptop = CGPoint(x: 200, y: 400)
  nonisolated static let nearLaptopNotch = CGPoint(x: 640, y: 940)
  nonisolated static let onLaptopNotch = CGPoint(x: 756, y: 970)
  nonisolated static let onLaptopShelf = CGPoint(x: 500, y: 800)
  nonisolated static let nearPill = CGPoint(x: 2700, y: 1400)
  nonisolated static let farOnExternal = CGPoint(x: 2792, y: 400)

  nonisolated static let finderFile: FakePasteboard.Item = [
    (.fileURL, Data(utf8: "file:///Users/test/Report.pdf")), (.plainText, Data(utf8: "Report.pdf")),
  ]
  nonisolated static let text: FakePasteboard.Item = [(.plainText, Data(utf8: "dropped words"))]

  // MARK: opening as a drop target

  @Test func aFileDraggedNearTheNotchOpensItAsADropTarget() throws {
    let rig = try NotchDropRig()
    rig.startDrag(Self.finderFile)

    rig.move(to: Self.farOnLaptop)
    #expect(rig.notch.phase(on: rig.laptop) == .closed)
    #expect(rig.drops.look(on: rig.laptop) == nil)

    rig.move(to: Self.nearLaptopNotch)
    #expect(rig.notch.phase(on: rig.laptop) == .open)
    #expect(rig.drops.look(on: rig.laptop) == .target)
    #expect(rig.notch.phase(on: rig.external) == .closed)
    #expect(rig.drops.look(on: rig.external) == nil)
    // At once: no hover delay for a drag.
    #expect(rig.scheduler.pendingCount == 0)
  }

  @Test func aDragNearThePillOpensThePillOnly() throws {
    let rig = try NotchDropRig()
    rig.startDrag(Self.text)

    rig.move(to: Self.farOnExternal)
    rig.move(to: Self.nearPill)

    #expect(rig.notch.phase(on: rig.external) == .open)
    #expect(rig.drops.look(on: rig.external) == .target)
    #expect(rig.notch.phase(on: rig.laptop) == .closed)
    #expect(rig.drops.look(on: rig.laptop) == nil)
  }

  /// Only one notch is open at a time, also for a drag.
  @Test func aDragNearThePillClosesTheOpenLaptopShelf() throws {
    let rig = try NotchDropRig()
    rig.notch.pointerDown(at: Self.onLaptopNotch)
    #expect(rig.notch.phase(on: rig.laptop) == .open)

    rig.startDrag(Self.text)
    rig.move(to: Self.nearPill)

    #expect(rig.notch.phase(on: rig.laptop) == .closed)
    #expect(rig.notch.phase(on: rig.external) == .open)
    #expect(rig.drops.look(on: rig.external) == .target)
  }

  struct OpenCase: Sendable, CustomTestStringConvertible {
    var name: String
    /// What the drag pasteboard holds when the drag moves; `nil`: nothing
    /// new was written since the mouse went down.
    var items: [FakePasteboard.Item]?
    var startsInTote = false
    var opens: Bool
    var testDescription: String { name }
  }

  nonisolated static let openCases: [OpenCase] = [
    OpenCase(name: "a Finder file", items: [finderFile], opens: true),
    OpenCase(name: "text", items: [text], opens: true),
    OpenCase(name: "an image", items: [[(.png, Data([1]))]], opens: true),
    OpenCase(
      name: "a file promise only", items: [[(.promisedFileURL, Data(utf8: "file:///tmp/x"))]],
      opens: true),
    OpenCase(
      name: "an app's private type only",
      items: [[(PasteboardType("com.example.private"), Data([1]))]], opens: false),
    OpenCase(name: "an empty drag", items: [], opens: false),
    // Moving a window or selecting text: the mouse is dragged, but nothing
    // is written to the drag pasteboard.
    OpenCase(name: "a mouse drag with no drag content", items: nil, opens: false),
    // S13: a card dragged out of the shelf starts with a mouse-down in a
    // Tote window.
    OpenCase(name: "Tote's own card", items: [finderFile], startsInTote: true, opens: false),
  ]

  @Test(arguments: openCases)
  func onlyADragToteCanTakeOpensTheNotch(_ row: OpenCase) throws {
    let rig = try NotchDropRig()
    rig.drops.mouseDown(inTote: row.startsInTote)
    if let items = row.items { rig.dragBoard.copy(items) }

    rig.move(to: Self.nearLaptopNotch)
    rig.move(to: Self.onLaptopNotch)

    #expect((rig.notch.phase(on: rig.laptop) == .open) == row.opens)
    // A file promise opens it to say it will be refused (round 1 fix 1).
    #expect((rig.drops.look(on: rig.laptop) != nil) == row.opens)
    // The drag's data is never read to decide: the type list only.
    #expect(rig.dragBoard.dataReads.isEmpty)
  }

  /// The type list is read once per drag, not on every mouse move.
  @Test func theTypeListIsReadOncePerDrag() throws {
    let rig = try NotchDropRig()
    rig.startDrag(Self.finderFile)
    for x in stride(from: 100, to: 700, by: 50) {
      rig.move(to: CGPoint(x: CGFloat(x), y: 960))
    }
    #expect(rig.dragBoard.typeReads == 1)
  }

  /// A mouse that moved before any mouse-down was seen (the helper started
  /// mid-drag) opens nothing: an old drag's types must not count.
  @Test func withoutAMouseDownNothingOpens() throws {
    let rig = try NotchDropRig()
    rig.dragBoard.copy([Self.finderFile])
    rig.move(to: Self.onLaptopNotch)
    #expect(rig.notch.phase(on: rig.laptop) != .open)
  }

  /// Round 1 fix 2: the drag pasteboard keeps the last drag's types for
  /// hours. A later window move or text selection (nothing new written)
  /// must not open the notch, and must not even read the type list.
  @Test func anEarlierDragsTypesDoNotOpenTheNotchOnALaterMouseDrag() throws {
    let rig = try NotchDropRig()
    rig.dragBoard.copy([Self.finderFile])
    rig.drops.mouseDown(inTote: false)

    rig.move(to: Self.nearLaptopNotch)
    rig.move(to: Self.onLaptopNotch)

    #expect(rig.notch.phase(on: rig.laptop) != .open)
    #expect(rig.drops.look(on: rig.laptop) == nil)
    #expect(rig.dragBoard.typeReads == 0)
  }

  /// Round 1 fix 3: far from every notch, the drag pasteboard's type list
  /// is not read; near one, it is read once.
  @Test func theTypeListIsReadOnlyNearANotch() throws {
    let rig = try NotchDropRig()
    rig.startDrag(Self.finderFile)

    rig.move(to: Self.farOnLaptop)
    rig.move(to: Self.farOnExternal)
    #expect(rig.dragBoard.typeReads == 0)

    rig.move(to: Self.nearLaptopNotch)
    #expect(rig.dragBoard.typeReads == 1)
    #expect(rig.drops.look(on: rig.laptop) == .target)
  }

  // MARK: refused before the drop (round 1 fix 1, user decision FINAL)

  struct EarlyCase: Sendable, CustomTestStringConvertible {
    var name: String
    /// `nil`: the host's settings have not arrived.
    var settings: (@Sendable (inout ToteProtocol.Settings) -> Void)? = { _ in }
    var item: FakePasteboard.Item
    var appInFront: SourceApp? = SourceApp(bundleID: "com.apple.finder", name: "Finder")
    /// `nil`: "Drop to save".
    var hint: DropRefusalHint?
    var testDescription: String { name }
  }

  nonisolated static let earlyCases: [EarlyCase] = [
    EarlyCase(name: "plain text", item: text, hint: nil),
    EarlyCase(name: "a Finder file", item: finderFile, hint: nil),
    EarlyCase(name: "paused", settings: { $0.paused = true }, item: text, hint: .paused),
    EarlyCase(
      name: "the app in front is ignored", settings: { $0.ignoredApps = ["com.apple.finder"] },
      item: text, hint: .ignoredApp),
    // The marker is data: not read before the drop, so the app is unknown.
    EarlyCase(
      name: "an ignored app in front, but the drag names its own source",
      settings: { $0.ignoredApps = ["com.apple.finder"] },
      item: text + [(.source, Data(utf8: "com.example.other"))], hint: nil),
    EarlyCase(
      name: "an ignored app, but no app in front is known",
      settings: { $0.ignoredApps = ["com.apple.finder"] }, item: text, appInFront: nil,
      hint: nil),
    EarlyCase(name: "concealed", item: text + [(.concealed, Data())], hint: .privateContent),
    EarlyCase(name: "transient", item: text + [(.transient, Data())], hint: .privateContent),
    EarlyCase(
      name: "auto-generated", item: text + [(.autoGenerated, Data())], hint: .privateContent),
    EarlyCase(
      name: "a password manager's type",
      item: text + [(PasteboardType("com.agilebits.onepassword"), Data())],
      hint: .privateContent),
    EarlyCase(
      name: "a type the user skips", settings: { $0.skippedTypes = ["public.rtf"] },
      item: [(.rtf, Data(utf8: "{\\rtf1 hi}")), (.plainText, Data(utf8: "hi"))],
      hint: .skippedType),
    EarlyCase(
      name: "a file promise only",
      item: [
        (.promisedFileURL, Data(utf8: "file:///tmp/x")),
        (
          PasteboardType("com.apple.pasteboard.promised-file-content-type"),
          Data(utf8: "public.jpeg")
        ),
      ], hint: .unsupported),
    EarlyCase(name: "before the host's settings", settings: nil, item: text, hint: .notReady),
    // Content checks: only the drop can tell.
    EarlyCase(
      name: "a card number (needs content)",
      item: [(.plainText, Data(utf8: "card 4111 1111 1111 1111 exp 12/30"))], hint: nil),
    EarlyCase(
      name: "over the size limit (needs content)", settings: { $0.maxItemSizeMB = 1 },
      item: [(.plainText, Data(repeating: 0x61, count: 1_000_001))], hint: nil),
  ]

  @Test(arguments: earlyCases)
  func whatToteKnowsItWillRefuseShowsBeforeTheDrop(_ row: EarlyCase) throws {
    let rig = try NotchDropRig(settingsIn: row.settings != nil)
    rig.frontmost.frontmostApp = row.appInFront
    if let change = row.settings {
      rig.pipelineRig.pipeline.apply(rig.pipelineRig.settings(change))
    }

    rig.startDrag(row.item)
    rig.move(to: Self.nearLaptopNotch)
    rig.move(to: Self.onLaptopShelf)

    let expected: NotchDropLook = row.hint.map(NotchDropLook.willRefuse) ?? .target
    #expect(rig.notch.phase(on: rig.laptop) == .open)
    #expect(rig.drops.look(on: rig.laptop) == expected)
    #expect(!rig.notch.allowsKey(on: rig.laptop))
    // AppKit's drop target gives the same answer: no drop when refused.
    let types = [row.item.map(\.0)]
    #expect(rig.drops.dragOver(types: types, fromTote: false, on: rig.laptop) == (row.hint == nil))
    #expect(rig.drops.look(on: rig.laptop) == expected)
    // Decided from the type list and the app in front: no data read.
    #expect(rig.dragBoard.dataReads.isEmpty)

    // Let go elsewhere: the look ends, nothing is stored.
    rig.drops.mouseUp()
    #expect(rig.drops.look(on: rig.laptop) == nil)
    #expect(try rig.clips().isEmpty)
  }

  /// Two dragged items, the second one concealed: the whole drag is
  /// refused before the drop, as private, and AppKit gets no drop.
  @Test func aDragWithAConcealedSecondItemWillBeRefusedAsPrivate() throws {
    let rig = try NotchDropRig()
    rig.drops.mouseDown(inTote: false)
    rig.dragBoard.copy([Self.text, [(.concealed, Data()), (.plainText, Data(utf8: "pw"))]])

    rig.move(to: Self.onLaptopNotch)

    #expect(rig.drops.look(on: rig.laptop) == .willRefuse(.privateContent))
    #expect(
      !rig.drops.dragOver(
        types: [[.plainText], [.concealed, .plainText]], fromTote: false, on: rig.laptop))
    #expect(rig.dragBoard.dataReads.isEmpty)
  }

  /// A check that needs content shows "Drop to save", then "Not saved"
  /// after the drop.
  @Test func aContentCheckStillRefusesAfterTheDrop() throws {
    let rig = try NotchDropRig()
    rig.pipelineRig.pipeline.apply(rig.pipelineRig.settings())
    let card: FakePasteboard.Item = [(.plainText, Data(utf8: "card 4111 1111 1111 1111 exp 12/30"))]

    rig.startDrag(card)
    rig.move(to: Self.onLaptopNotch)
    #expect(rig.drops.look(on: rig.laptop) == .target)
    rig.drop(card)
    rig.drops.mouseUp()

    #expect(rig.outcomes == [.skipped(.rule(.sensitiveContent(.cardNumber)))])
    #expect(rig.drops.look(on: rig.laptop) == .refused)
    #expect(try rig.clips().isEmpty)
  }

  /// Pause turned on while the drag is over the notch: the next move shows
  /// it; turned off again, "Drop to save" comes back.
  @Test func theEarlyLookFollowsTheRulesDuringTheDrag() throws {
    let rig = try NotchDropRig()
    rig.pipelineRig.pipeline.apply(rig.pipelineRig.settings())
    rig.startDrag(Self.text)
    rig.move(to: Self.onLaptopNotch)
    #expect(rig.drops.look(on: rig.laptop) == .target)

    rig.pipelineRig.pipeline.apply(rig.pipelineRig.settings { $0.paused = true })
    rig.move(to: Self.onLaptopShelf)
    #expect(rig.drops.look(on: rig.laptop) == .willRefuse(.paused))

    rig.pipelineRig.pipeline.apply(rig.pipelineRig.settings())
    rig.move(to: Self.onLaptopNotch)
    #expect(rig.drops.look(on: rig.laptop) == .target)
  }

  // MARK: leaving without a drop

  @Test func aDragThatLeavesWithoutADropClosesAfterTheLeaveDelay() throws {
    let rig = try NotchDropRig()
    rig.startDrag(Self.finderFile)
    rig.move(to: Self.nearLaptopNotch)
    #expect(rig.notch.phase(on: rig.laptop) == .open)

    rig.move(to: Self.farOnLaptop)
    #expect(rig.notch.phase(on: rig.laptop) == .open)
    rig.scheduler.advance(by: NotchTiming.leaveDelay)

    #expect(rig.notch.phase(on: rig.laptop) == .closed)
    #expect(rig.drops.look(on: rig.laptop) == nil)

    // The drag comes back: it opens again.
    rig.move(to: Self.nearLaptopNotch)
    #expect(rig.notch.phase(on: rig.laptop) == .open)
    #expect(rig.drops.look(on: rig.laptop) == .target)
  }

  @Test func aDragThatComesBackWithinTheDelayStaysOpen() throws {
    let rig = try NotchDropRig()
    rig.startDrag(Self.finderFile)
    rig.move(to: Self.nearLaptopNotch)
    rig.move(to: Self.farOnLaptop)
    rig.scheduler.advance(by: .milliseconds(200))
    rig.move(to: Self.onLaptopShelf)
    rig.scheduler.advance(by: .seconds(2))

    #expect(rig.notch.phase(on: rig.laptop) == .open)
    #expect(rig.drops.look(on: rig.laptop) == .target)
  }

  /// A drag let go somewhere else: the drop look ends at once; the notch
  /// then closes in the usual ways.
  @Test func aDragLetGoElsewhereEndsTheDropLook() throws {
    let rig = try NotchDropRig()
    rig.startDrag(Self.finderFile)
    rig.move(to: Self.nearLaptopNotch)
    rig.move(to: Self.onLaptopShelf)

    rig.drops.mouseUp()

    #expect(rig.drops.look(on: rig.laptop) == nil)
    #expect(rig.notch.phase(on: rig.laptop) == .open)
    rig.notch.pointerMoved(to: Self.farOnLaptop)
    rig.scheduler.advance(by: NotchTiming.leaveDelay)
    #expect(rig.notch.phase(on: rig.laptop) == .closed)
  }

  // MARK: a stored drop

  @Test func aStoredDropKeepsTheShelfOpenWithTheNewCardFirstAndSelected() async throws {
    let rig = try NotchDropRig()
    try await rig.historyOf("one", "two", "three")
    // The user had moved the selection off the first card.
    rig.shelf.handle(ShelfKeyPress(.right))
    #expect(rig.shelf.selection != rig.shelf.entries.first?.id)
    let clipboardBefore = rig.pipelineRig.pasteboard.changeCount

    rig.startDrag(Self.text)
    rig.move(to: Self.nearLaptopNotch)
    rig.move(to: Self.onLaptopShelf)
    let accepted = rig.drop(Self.text)
    rig.drops.mouseUp()
    await rig.shelf.settle()

    let clip = try #require(try rig.clips().first)
    #expect(accepted)
    #expect(clip.text == "dropped words")
    #expect(rig.outcomes == [.stored(clip.id)])
    #expect(rig.notch.phase(on: rig.laptop) == .open)
    #expect(rig.drops.look(on: rig.laptop) == nil)
    #expect(rig.shelf.entries.first?.id == clip.id)
    #expect(rig.shelf.selection == clip.id)
    #expect(rig.shelf.focus == .cards)
    // History only (R2 decision 4).
    #expect(rig.pipelineRig.pasteboard.changeCount == clipboardBefore)
    // It stays open until the usual close.
    rig.scheduler.advance(by: .seconds(5))
    #expect(rig.notch.phase(on: rig.laptop) == .open)
  }

  /// The same text as an older clip: dedupe moves that clip to the top, and
  /// it is the one selected.
  @Test func aDropOfAnOlderClipMovesItFirstAndSelectsIt() async throws {
    let rig = try NotchDropRig()
    try await rig.historyOf("dropped words", "two", "three")
    let older = try #require(try rig.clips().last)
    #expect(older.text == "dropped words")

    rig.startDrag(Self.text)
    rig.move(to: Self.onLaptopNotch)
    rig.drop(Self.text)
    await rig.shelf.settle()

    #expect(try rig.clips().count == 3)
    #expect(rig.outcomes == [.stored(older.id)])
    #expect(rig.shelf.entries.first?.id == older.id)
    #expect(rig.shelf.selection == older.id)
  }

  /// A chip filter or search that would hide the new card is cleared, so
  /// the new card shows first.
  @Test func aStoredDropClearsAFilterThatWouldHideTheNewCard() async throws {
    let rig = try NotchDropRig()
    try await rig.historyOf("one", "two")
    rig.shelf.pick(kind: .color)
    rig.shelf.searchText = "zzz"
    await rig.shelf.settle()
    #expect(rig.shelf.entries.isEmpty)

    rig.startDrag(Self.finderFile)
    rig.move(to: Self.onLaptopNotch)
    rig.drop(Self.finderFile)
    await rig.shelf.settle()

    let clip = try #require(try rig.clips().first)
    #expect(clip.kind == .file)
    #expect(rig.shelf.filter == .all)
    #expect(rig.shelf.searchText == "")
    #expect(rig.shelf.entries.first?.id == clip.id)
    #expect(rig.shelf.selection == clip.id)
  }

  /// The store runs on the worker; the shelf follows when it is done.
  @Test func theNewCardIsSelectedWhenTheStoreIsDone() async throws {
    let worker = HeldWorker()
    let rig = try NotchDropRig(worker: worker)
    try await rig.historyOf("one", "two")
    rig.shelf.handle(ShelfKeyPress(.right))

    rig.startDrag(Self.text)
    rig.move(to: Self.onLaptopNotch)
    #expect(rig.drop(Self.text))
    #expect(rig.outcomes.isEmpty)
    #expect(rig.drops.look(on: rig.laptop) == nil)

    worker.runAll()
    await rig.shelf.settle()

    let clip = try #require(try rig.clips().first)
    #expect(rig.outcomes == [.stored(clip.id)])
    #expect(rig.shelf.selection == clip.id)
    #expect(rig.notch.phase(on: rig.laptop) == .open)
  }

  /// A copy stored right after the drop, before the shelf has loaded: the
  /// dropped card stays the selected one, even though it is no longer first.
  @Test func aCopyRightAfterTheDropDoesNotTakeTheSelection() async throws {
    let worker = HeldWorker()
    let rig = try NotchDropRig(worker: worker)
    try await rig.historyOf("one", "two")
    worker.runAll()
    await rig.shelf.settle()
    rig.shelf.handle(ShelfKeyPress(.right))
    #expect(rig.shelf.selection != nil)

    rig.startDrag(Self.text)
    rig.move(to: Self.onLaptopNotch)
    rig.drop(Self.text)
    worker.runAll()
    rig.pipelineRig.storeClock.advance(seconds: 1)
    rig.pipelineRig.copyText("copied at once after")
    rig.pipelineRig.poll()
    worker.runAll()
    await rig.shelf.settle()

    let dropped = try #require(try rig.clips().first { $0.text == "dropped words" })
    #expect(rig.outcomes == [.stored(dropped.id)])
    // The copy is newer, so the dropped card is second.
    #expect(rig.shelf.entries.map(\.id).dropFirst().first == dropped.id)
    #expect(rig.shelf.selection == dropped.id)
  }

  /// The drag's app is the app in front: the notch never takes focus, so
  /// the app the drag came from is still active.
  @Test func theClipNamesTheAppInFront() async throws {
    let rig = try NotchDropRig()
    rig.pipelineRig.pipeline.apply(rig.pipelineRig.settings())

    rig.startDrag(Self.finderFile)
    rig.move(to: Self.onLaptopNotch)
    rig.drop(Self.finderFile)

    #expect(try rig.clips().first?.sourceApp == "com.apple.finder")
  }

  /// A drop that lands before the monitor opened the notch still leaves the
  /// shelf open with the new card, and still takes no key focus.
  @Test func aDropOnAClosedNotchOpensItWithoutKeyFocus() async throws {
    let rig = try NotchDropRig()
    rig.pipelineRig.pipeline.apply(rig.pipelineRig.settings())

    rig.drop(Self.text)
    await rig.shelf.settle()

    let clip = try #require(try rig.clips().first)
    #expect(rig.notch.phase(on: rig.laptop) == .open)
    #expect(!rig.notch.allowsKey(on: rig.laptop))
    #expect(rig.shelf.selection == clip.id)
  }

  // MARK: a refused drop

  struct RefusedCase: Sendable, CustomTestStringConvertible {
    var name: String
    var settings: (@Sendable (inout ToteProtocol.Settings) -> Void)?
    var item: FakePasteboard.Item
    var outcome: DropOutcome
    var testDescription: String { name }
  }

  nonisolated static let refusedCases: [RefusedCase] = [
    RefusedCase(
      name: "paused", settings: { $0.paused = true }, item: text,
      outcome: .skipped(.rule(.paused))),
    // User decision (FINAL): refused for now.
    RefusedCase(
      name: "a file promise only", settings: { _ in },
      item: [
        (.promisedFileURL, Data(utf8: "file:///tmp/x")),
        (
          PasteboardType("com.apple.pasteboard.promised-file-content-type"),
          Data(utf8: "public.jpeg")
        ),
      ], outcome: .skipped(.nothingToStore)),
    RefusedCase(
      name: "concealed", settings: { _ in },
      item: [(.concealed, Data()), (.plainText, Data(utf8: "pw"))],
      outcome: .skipped(.rule(.sensitiveType(PasteboardType.concealed.rawValue)))),
    RefusedCase(
      name: "the app in front is ignored", settings: { $0.ignoredApps = ["com.apple.finder"] },
      item: text, outcome: .skipped(.rule(.ignoredApp("com.apple.finder")))),
    RefusedCase(
      name: "a link to no file", settings: { _ in },
      item: [(.fileURL, Data(utf8: "https://example.com/x"))], outcome: .skipped(.nothingToStore)),
    RefusedCase(name: "before the host's settings", settings: nil, item: text, outcome: .notReady),
  ]

  @Test(arguments: refusedCases)
  func aRefusedDropShowsTheRefusedLookThenTheShelf(_ row: RefusedCase) throws {
    let rig = try NotchDropRig(settingsIn: row.settings != nil)
    if let change = row.settings {
      rig.pipelineRig.pipeline.apply(rig.pipelineRig.settings(change))
    }

    rig.startDrag(row.item)
    rig.move(to: Self.onLaptopNotch)
    let accepted = rig.drop(row.item)
    rig.drops.mouseUp()

    #expect(!accepted)
    #expect(rig.outcomes == [row.outcome])
    #expect(try rig.clips().isEmpty)
    #expect(rig.drops.look(on: rig.laptop) == .refused)
    #expect(rig.drops.look(on: rig.external) == nil)
    #expect(rig.notch.phase(on: rig.laptop) == .open)
    #expect(!rig.notch.allowsKey(on: rig.laptop))

    rig.scheduler.advance(by: NotchDrops.refusedDuration - .milliseconds(1))
    #expect(rig.drops.look(on: rig.laptop) == .refused)
    rig.scheduler.advance(by: .milliseconds(1))
    #expect(rig.drops.look(on: rig.laptop) == nil)
    #expect(rig.notch.phase(on: rig.laptop) == .open)
  }

  /// A new drag while the refused look shows: the drop target again.
  @Test func aNewDragEndsTheRefusedLook() throws {
    let rig = try NotchDropRig()
    rig.pipelineRig.pipeline.apply(rig.pipelineRig.settings { $0.paused = true })
    rig.startDrag(Self.text)
    rig.move(to: Self.onLaptopNotch)
    rig.drop(Self.text)
    rig.drops.mouseUp()
    #expect(rig.drops.look(on: rig.laptop) == .refused)

    rig.startDrag(Self.finderFile)
    rig.move(to: Self.onLaptopShelf)

    // Still paused, so the new drag shows that at once (round 1 fix 1).
    #expect(rig.drops.look(on: rig.laptop) == .willRefuse(.paused))
  }

  // MARK: S13 drag-out

  /// A card dragged out of the shelf and back: no drop target, nothing
  /// stored, no refused look either.
  @Test func aCardDraggedOutOfTheShelfAndBackDoesNothing() async throws {
    let rig = try NotchDropRig()
    try await rig.historyOf("one", "two")
    rig.notch.pointerDown(at: Self.onLaptopNotch)
    let before = try rig.clips()

    rig.drops.mouseDown(inTote: true)
    rig.dragBoard.copy([Self.text])
    rig.move(to: Self.farOnLaptop)
    rig.scheduler.advance(by: NotchTiming.leaveDelay)
    #expect(rig.notch.phase(on: rig.laptop) == .closed)
    rig.move(to: Self.nearLaptopNotch)
    rig.move(to: Self.onLaptopNotch)
    #expect(rig.notch.phase(on: rig.laptop) != .open)
    #expect(rig.drops.look(on: rig.laptop) == nil)

    // Even if AppKit delivers the drop: AppKit's drag source is Tote.
    #expect(!rig.drops.dragOver(types: [[.plainText]], fromTote: true, on: rig.laptop))
    #expect(!rig.drop(Self.text, fromTote: true))

    #expect(try rig.clips() == before)
    #expect(rig.outcomes.isEmpty)
    #expect(rig.drops.look(on: rig.laptop) == nil)
  }

  // MARK: the drop view's questions

  @Test func theDropViewAcceptsWhatOpensTheTarget() throws {
    let rig = try NotchDropRig()
    #expect(rig.drops.dragOver(types: [[.fileURL]], fromTote: false, on: rig.laptop))
    // It opens the notch too, if the monitor has not yet.
    #expect(rig.notch.phase(on: rig.laptop) == .open)
    #expect(rig.drops.look(on: rig.laptop) == .target)
    #expect(!rig.notch.allowsKey(on: rig.laptop))

    let other = try NotchDropRig()
    #expect(
      !other.drops.dragOver(
        types: [[PasteboardType("com.example.private")]], fromTote: false, on: other.laptop))
    #expect(other.notch.phase(on: other.laptop) == .closed)
    #expect(!other.drops.dragOver(types: [[.fileURL]], fromTote: true, on: other.laptop))
    #expect(other.notch.phase(on: other.laptop) == .closed)
  }

  // MARK: key focus (AGENTS.md rule 5, B1)

  @Test func theNotchNeverTakesKeyDuringADragOrAfterTheDrop() async throws {
    let rig = try NotchDropRig()
    try await rig.historyOf("one")

    rig.startDrag(Self.text)
    rig.move(to: Self.nearLaptopNotch)
    #expect(rig.notch.phase(on: rig.laptop) == .open)
    #expect(!rig.notch.allowsKey(on: rig.laptop))
    rig.move(to: Self.onLaptopShelf)
    #expect(!rig.notch.allowsKey(on: rig.laptop))

    rig.drop(Self.text)
    rig.drops.mouseUp()
    await rig.shelf.settle()
    #expect(!rig.notch.allowsKey(on: rig.laptop))
    #expect(!rig.notch.allowsKey(on: rig.external))

    // A click on the shelf is the user turning to Tote: as for a shelf
    // opened by a click, it may take key now (search field typing).
    rig.notch.pointerDown(at: Self.onLaptopShelf)
    #expect(rig.notch.phase(on: rig.laptop) == .open)
    #expect(rig.notch.allowsKey(on: rig.laptop))
  }

  @Test func theShortcutOnADragOpenedShelfMayTakeKey() throws {
    let rig = try NotchDropRig()
    rig.startDrag(Self.text)
    rig.move(to: Self.onLaptopNotch)
    rig.drops.mouseUp()
    #expect(!rig.notch.allowsKey(on: rig.laptop))

    rig.notch.openFromShortcut(pointerAt: Self.onLaptopShelf)

    #expect(rig.notch.allowsKey(on: rig.laptop))
  }

  /// A click outside closes it; the next open by a click takes key as
  /// before (the drag's "no key" does not stick).
  @Test func afterADragOpenedShelfClosesAClickOpenTakesKeyAgain() throws {
    let rig = try NotchDropRig()
    rig.startDrag(Self.text)
    rig.move(to: Self.onLaptopNotch)
    rig.drops.mouseUp()
    rig.notch.pointerDown(at: Self.farOnLaptop)
    #expect(rig.notch.phase(on: rig.laptop) == .closed)

    rig.notch.pointerDown(at: Self.onLaptopNotch)

    #expect(rig.notch.phase(on: rig.laptop) == .open)
    #expect(rig.notch.allowsKey(on: rig.laptop))
  }

  /// The shelf was open from a click (and key) when a drag came in: it
  /// keeps key, as the user opened it.
  @Test func aShelfOpenedByAClickKeepsKeyWhenADragComesIn() throws {
    let rig = try NotchDropRig()
    rig.notch.pointerDown(at: Self.onLaptopNotch)
    #expect(rig.notch.allowsKey(on: rig.laptop))

    rig.startDrag(Self.text)
    rig.move(to: Self.onLaptopShelf)

    #expect(rig.drops.look(on: rig.laptop) == .target)
    #expect(rig.notch.allowsKey(on: rig.laptop))
  }

  /// Hover and click still open as before (S9).
  @Test func hoverAndClickStillWork() throws {
    let rig = try NotchDropRig()
    rig.notch.pointerMoved(to: Self.onLaptopNotch)
    rig.scheduler.advance(by: NotchTiming.hoverDelay)
    #expect(rig.notch.phase(on: rig.laptop) == .peek)
    rig.drops.mouseDown(inTote: false)
    rig.notch.pointerDown(at: Self.onLaptopNotch)
    #expect(rig.notch.phase(on: rig.laptop) == .open)
    #expect(rig.notch.allowsKey(on: rig.laptop))
    #expect(rig.drops.look(on: rig.laptop) == nil)
  }
}

/// The notch, the shelf and the pipeline, joined as the helper joins them.
@MainActor final class NotchDropRig {
  let pipelineRig: PipelineRig
  let scheduler = FakeScheduler()
  let notch: NotchModel
  let shelf: ShelfModel
  /// Stands in for `NSPasteboard(name: .drag)`.
  let dragBoard = FakePasteboard()
  let frontmost = FakeFrontmostApp(SourceApp(bundleID: "com.apple.finder", name: "Finder"))
  let drops: NotchDrops
  let laptop = NotchDropsTests.laptop.id
  let external = NotchDropsTests.external.id
  private(set) var outcomes: [DropOutcome] = []

  /// `settingsIn`: the host's first settings have arrived (as after hello);
  /// false for the cases before them.
  init(worker: any PipelineWorker = ImmediateWorker(), settingsIn: Bool = true) throws {
    pipelineRig = try PipelineRig.inMemory(worker: worker)
    if settingsIn { pipelineRig.pipeline.apply(pipelineRig.settings()) }
    notch = NotchModel(scheduler: scheduler)
    notch.update(
      screens: [NotchDropsTests.laptop, NotchDropsTests.external], settings: NotchScreenSettings())
    let shelf = ShelfModel(source: StoreShelfSource(store: pipelineRig.store))
    self.shelf = shelf
    // As `HelperAssembly.connectPipeline`.
    pipelineRig.pipeline.onChange = { shelf.refresh() }
    drops = NotchDrops(
      notch: notch, taker: pipelineRig.pipeline, shelf: shelf, frontmost: frontmost,
      dragPasteboard: dragBoard, scheduler: scheduler)
    drops.onOutcome = { [unowned self] in outcomes.append($0) }
  }

  /// Settings in, `texts` copied oldest first, the shelf opened and loaded.
  func historyOf(_ texts: String...) async throws {
    pipelineRig.pipeline.apply(pipelineRig.settings())
    for text in texts {
      pipelineRig.storeClock.advance(seconds: 1)
      pipelineRig.copyText(text)
      pipelineRig.poll()
    }
    // A drop after this is newer than every clip.
    pipelineRig.storeClock.advance(seconds: 1)
    shelf.opened()
    await shelf.settle()
  }

  /// A drag starts in another app: the mouse goes down there, and the app
  /// writes the drag pasteboard.
  func startDrag(_ item: FakePasteboard.Item) {
    drops.mouseDown(inTote: false)
    dragBoard.copy([item])
  }

  /// One mouse-dragged event, as `NotchWindowController` passes it on.
  func move(to point: CGPoint) {
    notch.pointerMoved(to: point)
    drops.mouseDragged(to: point)
  }

  /// AppKit's `performDragOperation` on the laptop's panel.
  @discardableResult
  func drop(_ item: FakePasteboard.Item, fromTote: Bool = false, on screen: ScreenID? = nil)
    -> Bool
  {
    drops.drop(FakeDrop(item: item), on: screen ?? laptop, fromTote: fromTote)
  }

  func clips() throws -> [Clip] { try pipelineRig.store.recentClips(limit: 100) }
}
