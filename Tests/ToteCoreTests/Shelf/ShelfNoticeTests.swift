import Foundation
import Testing
import os

@testable import ToteCore

/// The one-time notice (BUILD_PLAN S16, DESIGN.md decision 15): what it
/// says, when it shows, and how it goes away for good.
@MainActor @Suite struct ShelfNoticeTests {
  /// A ledger in memory that counts its writes.
  final class FakeLedger: NoticeLedger {
    private let state: OSAllocatedUnfairLock<(seen: Bool, writes: Int)>
    init(seen: Bool = false) { state = OSAllocatedUnfairLock(initialState: (seen, 0)) }
    var writes: Int { state.withLock { $0.writes } }
    func hasSeenFirstRunNotice() -> Bool { state.withLock { $0.seen } }
    func markFirstRunNoticeSeen() {
      state.withLock {
        $0.seen = true
        $0.writes += 1
      }
    }
  }

  let source = FakeShelfSource(ShelfModelTests.clips(3))
  let model: ShelfModel
  let recorder = ShelfModelTests.ActionRecorder()

  init() {
    model = ShelfModel(
      source: source, now: { ShelfModelTests.now }, calendar: ShelfModelTests.calendar)
    model.onAction = { [recorder] in recorder.actions.append($0) }
  }

  private func open() async {
    model.opened()
    await model.settle()
  }

  // MARK: what it says

  @Test func itSaysWhatToteDoesWhatItSkipsWhatPermissionsAddAndWhereToTurnItOff() {
    let notice = ShelfNotice.firstRun(hostName: "Example")
    #expect(notice.title == "Tote is saving your clipboard history")
    #expect(
      notice.lines == [
        "Passwords and other private copies are skipped.",
        "More permissions unlock more: Accessibility pastes with Enter, Screen Recording captures text.",
        "To pause Tote or turn it off, open Example Settings.",
      ])
    #expect(notice.button == "Got it")
  }

  struct NameRow: Sendable {
    let name: String?
    let line: String
  }

  nonisolated static let generic =
    "To pause Tote or turn it off, open the settings of the app that runs it."

  @Test(arguments: [
    NameRow(name: nil, line: generic),
    NameRow(name: "", line: generic),
    NameRow(name: " \n", line: generic),
    NameRow(name: "  Example  ", line: "To pause Tote or turn it off, open Example Settings."),
    NameRow(name: String(repeating: "x", count: 41), line: generic),
    NameRow(
      name: String(repeating: "x", count: 40),
      line: "To pause Tote or turn it off, open \(String(repeating: "x", count: 40)) Settings."),
  ])
  func theLastLineNamesTheHostOnlyWhenTheNameIsUsable(row: NameRow) {
    #expect(ShelfNotice.firstRun(hostName: row.name).lines.last == row.line)
  }

  // MARK: when it shows

  @Test func itShowsUntilTheUserHasSeenIt() async {
    let ledger = FakeLedger()
    model.offerFirstRunNotice(ledger: ledger, hostName: "Example")
    await open()
    #expect(model.notice == .firstRun(hostName: "Example"))
    // Closing and opening again without "Got it" keeps it.
    await open()
    #expect(model.notice != nil)
    #expect(ledger.writes == 0)
  }

  @Test func itNeverShowsOnceSeen() async {
    model.offerFirstRunNotice(ledger: FakeLedger(seen: true), hostName: "Example")
    await open()
    #expect(model.notice == nil)
  }

  @Test func gotItHidesItAndRemembersIt() async {
    let ledger = FakeLedger()
    model.offerFirstRunNotice(ledger: ledger, hostName: nil)
    await open()
    model.dismissNotice()
    model.dismissNotice()
    #expect(model.notice == nil)
    #expect(ledger.writes == 1)
    #expect(ledger.hasSeenFirstRunNotice())

    // A new helper run with the same ledger: no notice.
    let next = ShelfModel(source: source)
    next.offerFirstRunNotice(ledger: ledger, hostName: nil)
    #expect(next.notice == nil)
  }

  // MARK: keys while it shows

  /// The cards are hidden behind the notice, so Enter must not paste a
  /// card the user cannot see; it is "Got it".
  @Test func enterIsGotItAndPastesNothing() async {
    let ledger = FakeLedger()
    model.offerFirstRunNotice(ledger: ledger, hostName: nil)
    await open()
    #expect(model.handle(ShelfKeyPress(.enter)))
    #expect(model.notice == nil)
    #expect(recorder.actions.isEmpty)
    #expect(ledger.writes == 1)
  }

  /// Chief-of-staff ruling (S16 review 1): only "Got it" (the button, or
  /// Enter, its key) marks the notice seen for good. Any other card key
  /// hides it for this open only, and acts on no card.
  @Test(arguments: [ShelfCommand.move(.next), .move(.last), .togglePreview, .copy])
  func aCardCommandHidesTheNoticeForThisOpenOnly(command: ShelfCommand) async {
    let ledger = FakeLedger()
    model.offerFirstRunNotice(ledger: ledger, hostName: nil)
    await open()
    model.perform(command)
    #expect(model.notice == nil)
    #expect(model.selection == 1)
    #expect(model.previewed == nil)
    #expect(recorder.actions.isEmpty)
    #expect(ledger.writes == 0)
    await open()
    #expect(model.notice != nil)
  }

  @Test func typingHidesTheNoticeForThisOpenAndSearches() async {
    let ledger = FakeLedger()
    model.offerFirstRunNotice(ledger: ledger, hostName: nil)
    await open()
    model.perform(.focusSearch(typing: "c"))
    #expect(model.notice == nil)
    #expect(model.searchText == "c")
    #expect(model.focus == .search)
    #expect(ledger.writes == 0)
    await open()
    #expect(model.notice != nil)
  }

  @Test func gotItAfterTheNoticeWasHiddenStillNeedsTheButton() async {
    let ledger = FakeLedger()
    model.offerFirstRunNotice(ledger: ledger, hostName: nil)
    await open()
    model.perform(.move(.next))
    // Hidden for this open: Enter now acts on the cards again.
    #expect(model.handle(ShelfKeyPress(.enter)))
    #expect(recorder.actions == [.paste(1)])
    #expect(ledger.writes == 0)
  }

  @Test func aHostActionOrQuickNoteSendsNothingWhileTheNoticeShows() async {
    model.hostActions = [ShelfHostAction(id: "quick-note", label: "Quick note", kinds: nil)]
    model.offerFirstRunNotice(ledger: FakeLedger(), hostName: nil)
    await open()
    model.use(.quickNote)
    #expect(recorder.actions.isEmpty)
    #expect(model.notice != nil)
  }

  // MARK: the real ledger

  @Test func theStoreLedgerKeepsTheAnswerInTheStore() throws {
    let store = try StoreFixtures.inMemoryStore()
    let ledger = StoreNoticeLedger(store: store)
    #expect(!ledger.hasSeenFirstRunNotice())
    ledger.markFirstRunNoticeSeen()
    #expect(ledger.hasSeenFirstRunNotice())
    #expect(StoreNoticeLedger(store: store).hasSeenFirstRunNotice())
    #expect(try store.setting(Bool.self, forKey: StoreNoticeLedger.key) == true)
  }

  @Test func theStoreLedgerSurvivesReopeningTheStoreOnDisk() throws {
    let folder = try StoreFixtures.temporaryFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    StoreNoticeLedger(store: try ClipStore(dataDir: folder)).markFirstRunNoticeSeen()
    #expect(StoreNoticeLedger(store: try ClipStore(dataDir: folder)).hasSeenFirstRunNotice())
  }
}
