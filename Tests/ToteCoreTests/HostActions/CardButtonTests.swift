import Foundation
import Testing

@testable import ToteCore

/// The host's buttons on each card (item R1): which actions a card shows as
/// buttons next to the eye and star. `CardButtonModelTests` has what a
/// click on one does.
@Suite struct CardButtonTests {
  typealias P = ToteProtocol

  /// SF Symbol names a test Mac "has". Every other name is unknown.
  struct FakeSymbols: SymbolCatalog {
    var known: Set<String> = ["bubble.left", "paperclip", "note.text", "star"]
    func has(symbol name: String) -> Bool { known.contains(name) }
  }

  static func action(
    _ id: String, _ types: [P.HostActionType] = [.any], symbol: String? = "bubble.left",
    button: Bool? = true, label: String = "Label"
  ) -> P.HostAction {
    P.HostAction(id: id, label: label, types: types, symbol: symbol, cardButton: button)
  }

  // MARK: which buttons a card shows

  struct Row: Sendable, CustomTestStringConvertible {
    let name: String
    let actions: [P.HostAction]
    var kind: ClipKind = .text
    let buttons: [String]
    var testDescription: String { name }
  }

  static let rows: [Row] = [
    Row(name: "no actions", actions: [], buttons: []),
    Row(name: "one marked", actions: [action("a")], buttons: ["a"]),
    Row(
      name: "flag absent: menu only", actions: [action("a", button: nil)], buttons: []),
    Row(
      name: "flag false: menu only", actions: [action("a", button: false)], buttons: []),
    Row(
      name: "two marked, in the host's order",
      actions: [action("b"), action("a")], buttons: ["b", "a"]),
    Row(
      name: "three marked: the first two",
      actions: [action("a"), action("b"), action("c")], buttons: ["a", "b"]),
    Row(
      name: "unmarked ones between do not take a place",
      actions: [action("a", button: false), action("b"), action("c", button: nil), action("d")],
      buttons: ["b", "d"]),
    Row(
      name: "not for this kind: skipped, the next one fills",
      actions: [action("a", [.image]), action("b", [.text]), action("c"), action("d")],
      buttons: ["b", "c"]),
    Row(
      name: "for this kind",
      actions: [action("a", [.text]), action("b", [.image])], kind: .image, buttons: ["b"]),
    Row(
      name: "no kinds at all", actions: [action("a", [])], kind: .text, buttons: []),
    Row(
      name: "flag without a symbol: no button, the next one fills",
      actions: [action("a", symbol: nil), action("b"), action("c")], buttons: ["b", "c"]),
    Row(
      name: "a symbol this Mac does not have: no button",
      actions: [action("a", symbol: "tote.no.such.symbol"), action("b", symbol: "paperclip")],
      buttons: ["b"]),
    Row(
      name: "an empty symbol: no button", actions: [action("a", symbol: "")], buttons: []),
    Row(
      name: "a long label: still a button",
      actions: [action("a", label: String(repeating: "L", count: 40))], buttons: ["a"]),
  ]

  @Test(arguments: rows)
  func aCardShowsTheFirstTwoMarkedActionsForItsKind(row: Row) {
    let list = ShelfHostAction.list(row.actions, symbols: FakeSymbols())
    #expect(list.cardButtons(for: row.kind).map(\.id) == row.buttons)
  }

  @Test func everyActionStaysInTheMenuWhateverItsButton() {
    let list = ShelfHostAction.list(
      [
        Self.action("a"), Self.action("b"), Self.action("c"), Self.action("d", symbol: nil),
        Self.action("e", symbol: "tote.no.such.symbol"), Self.action("f", button: false),
      ], symbols: FakeSymbols())
    #expect(list.for(.text).map(\.id) == ["a", "b", "c", "d", "e", "f"])
  }

  @Test func theLimitIsTwo() {
    #expect(ShelfHostAction.cardButtonLimit == 2)
  }

  /// The view draws `symbol` as is: an action that shows as a button always
  /// has one this Mac can draw, so no button is ever empty.
  @Test func anActionKeepsOnlyASymbolThisMacHas() {
    let list = ShelfHostAction.list(
      [Self.action("a", symbol: "paperclip"), Self.action("b", symbol: "tote.no.such.symbol")],
      symbols: FakeSymbols())
    #expect(list.map(\.symbol) == ["paperclip", nil])
    #expect(list.map(\.isCardButton) == [true, true])
  }

  /// The real catalog (NSImage's SF Symbols). Reads no clipboard, screen
  /// or keyboard.
  @Test func theSystemCatalogKnowsRealSymbolsOnly() {
    let symbols = SystemSymbolCatalog()
    #expect(symbols.has(symbol: "star"))
    #expect(symbols.has(symbol: "bubble.left"))
    #expect(!symbols.has(symbol: "tote.no.such.symbol"))
    #expect(!symbols.has(symbol: ""))
  }

}

/// A click on a host button on a card (item R1): the menu's path.
@MainActor @Suite struct CardButtonModelTests {
  let source = FakeShelfSource([
    ShelfModelTests.clip(1, "a note"),
    ShelfModelTests.clip(2, kind: .image),
    ShelfModelTests.clip(3, kind: .file),
  ])
  let model: ShelfModel
  let recorder = ShelfModelTests.ActionRecorder()

  static let chat = ShelfHostAction(
    id: "send-to-chat", label: "Send to chat", kinds: nil, symbol: "bubble.left",
    isCardButton: true)
  static let attach = ShelfHostAction(
    id: "attach", label: "Attach", kinds: [.image], symbol: "paperclip", isCardButton: true)
  static let note = ShelfHostAction(
    id: "note", label: "Note", kinds: [.text], symbol: "note.text", isCardButton: false)

  init() {
    model = ShelfModel(
      source: source, now: { ShelfModelTests.now }, calendar: ShelfModelTests.calendar)
    model.onAction = { [recorder] in recorder.actions.append($0) }
  }

  private func open(with hostActions: [ShelfHostAction]) async {
    model.hostActions = hostActions
    model.opened()
    await model.settle()
  }

  @Test func eachCardShowsTheButtonsForItsKind() async {
    await open(with: [Self.note, Self.attach, Self.chat])
    #expect(model.cardButtons(for: 1).map(\.id) == ["send-to-chat"])
    #expect(model.cardButtons(for: 2).map(\.id) == ["attach", "send-to-chat"])
    #expect(model.cardButtons(for: 3).map(\.id) == ["send-to-chat"])
    #expect(model.cardButtons(for: 99).isEmpty)
  }

  @Test func aButtonClickSendsTheActionWithTheClipAndSelectsTheCard() async {
    await open(with: [Self.chat, Self.attach])
    model.pressCardButton(Self.attach.id, on: 2)
    #expect(recorder.actions == [.host(actionID: "attach", clipID: 2)])
    #expect(model.selection == 2)
  }

  /// The same guard as a pick from the menu (`ShelfModel.pick`): a button
  /// drawn before the host changed its list, or for a kind the action does
  /// not take, sends no clip.
  @Test func aButtonClickForAnActionTheCardDoesNotOfferSendsNothing() async {
    await open(with: [Self.chat, Self.attach])
    model.pressCardButton(Self.attach.id, on: 1)
    model.pressCardButton("gone", on: 1)
    model.pressCardButton(Self.chat.id, on: 99)
    #expect(recorder.actions.isEmpty)
  }

  @Test func aButtonClickWhileTheNoticeShowsSendsNothing() async {
    model.offerFirstRunNotice(ledger: UnseenLedger(), hostName: nil)
    await open(with: [Self.chat])
    #expect(model.notice != nil)
    model.pressCardButton(Self.chat.id, on: 1)
    #expect(recorder.actions.isEmpty)
  }

  final class UnseenLedger: NoticeLedger {
    func hasSeenFirstRunNotice() -> Bool { false }
    func markFirstRunNoticeSeen() {}
  }
}
