import Foundation
import Testing

@testable import ToteCore

/// Host actions (BUILD_PLAN S16): which clips each one shows on, the rules
/// the helper checks before it takes a list, and `actions.set` in the
/// session.
@Suite struct HostActionTests {
  typealias P = ToteProtocol

  static func action(_ id: String, _ label: String = "Label", _ types: [P.HostActionType])
    -> P.HostAction
  {
    P.HostAction(id: id, label: label, types: types)
  }

  // MARK: which clips an action shows on

  struct KindRow: Sendable, CustomTestStringConvertible {
    let types: [P.HostActionType]
    let shows: Set<ClipKind>
    var testDescription: String { types.map(\.rawValue).joined(separator: "+") }
  }

  static let kindRows: [KindRow] = [
    KindRow(types: [.any], shows: Set(ClipKind.allCases)),
    KindRow(types: [.text, .image], shows: [.text, .image]),
    KindRow(types: [.file], shows: [.file]),
    KindRow(types: [.link, .color, .code, .json], shows: [.link, .color, .code, .json]),
    KindRow(types: [.text, .any], shows: Set(ClipKind.allCases)),
    KindRow(types: [], shows: []),
  ]

  @Test(arguments: kindRows)
  func anActionShowsOnTheKindsItNames(row: KindRow) {
    let action = ShelfHostAction(
      Self.action("a", "A", row.types), symbols: CardButtonTests.FakeSymbols())
    for kind in ClipKind.allCases {
      #expect(action.applies(to: kind) == row.shows.contains(kind), "\(kind)")
    }
  }

  @Test func everyHostActionTypeButAnyNamesAClipKind() {
    for type in P.HostActionType.allCases where type != .any {
      #expect(ClipKind(rawValue: type.rawValue) != nil, "\(type)")
    }
    #expect(P.HostActionType.allCases.count == ClipKind.allCases.count + 1)
  }

  @Test func theActionListKeepsTheHostsOrder() {
    let list = ShelfHostAction.list(
      [
        Self.action("b", "B", [.any]), Self.action("a", "A", [.text]),
        Self.action("c", "C", [.image]),
      ], symbols: CardButtonTests.FakeSymbols())
    #expect(list.map(\.id) == ["b", "a", "c"])
    #expect(list.for(.text).map(\.id) == ["b", "a"])
    #expect(list.for(.image).map(\.id) == ["b", "c"])
    #expect(list.for(.file).map(\.id) == ["b"])
  }

  @Test func quickNoteIsTheActionWithTheQuickNoteID() {
    #expect(ShelfHostAction.quickNoteID == "quick-note")
    let with = ShelfHostAction.list(
      [
        Self.action("send-to-chat", "Send to chat", [.any]),
        Self.action("quick-note", "Quick note", [.text, .image]),
      ], symbols: CardButtonTests.FakeSymbols())
    #expect(with.quickNote?.label == "Quick note")
    let without = ShelfHostAction.list(
      [Self.action("send-to-chat", "Send to chat", [.any])], symbols: CardButtonTests.FakeSymbols())
    #expect(without.quickNote == nil)
  }

  // MARK: the rules the helper checks

  struct CheckRow: Sendable, CustomTestStringConvertible {
    let name: String
    let actions: [P.HostAction]
    let problem: String?
    var testDescription: String { name }
  }

  static let checkRows: [CheckRow] = [
    CheckRow(name: "none", actions: [], problem: nil),
    CheckRow(
      name: "two good ones",
      actions: [action("send-to-chat", "Send to chat", [.any]), action("quick-note", "Note", [])],
      problem: nil),
    CheckRow(
      name: "empty id", actions: [action("", "A", [.any])],
      problem: "$.actions[0].id: must not be empty"),
    CheckRow(
      name: "empty label", actions: [action("a", "A", [.any]), action("b", "", [.any])],
      problem: "$.actions[1].label: must have text"),
    CheckRow(
      name: "blank label", actions: [action("a", " \n\t", [.any])],
      problem: "$.actions[0].label: must have text"),
    CheckRow(
      name: "same id twice",
      actions: [action("a", "A", [.any]), action("b", "B", [.any]), action("a", "C", [.text])],
      problem: "$.actions[2].id: used by an earlier action"),
    CheckRow(
      name: "label of 40",
      actions: [action("a", String(repeating: "L", count: 40), [.any])], problem: nil),
    CheckRow(
      name: "label of 41",
      actions: [action("a", String(repeating: "L", count: 41), [.any])],
      problem: "$.actions[0].label: at most 40 characters"),
    CheckRow(
      name: "label of 40 emoji",
      actions: [action("a", String(repeating: "👍🏽", count: 40), [.any])], problem: nil),
    CheckRow(
      name: "id of 100",
      actions: [action(String(repeating: "i", count: 100), "A", [.any])], problem: nil),
    CheckRow(
      name: "id of 101",
      actions: [action("a", "A", [.any]), action(String(repeating: "i", count: 101), "B", [.any])],
      problem: "$.actions[1].id: at most 100 characters"),
    CheckRow(
      name: "symbol of 100",
      actions: [
        P.HostAction(
          id: "a", label: "A", types: [.any], symbol: String(repeating: "s", count: 100),
          cardButton: true)
      ], problem: nil),
    CheckRow(
      name: "symbol of 101",
      actions: [
        action("a", "A", [.any]),
        P.HostAction(
          id: "b", label: "B", types: [.any], symbol: String(repeating: "s", count: 101)),
      ],
      problem: "$.actions[1].symbol: at most 100 characters"),
    CheckRow(
      name: "flag without a symbol is not refused",
      actions: [P.HostAction(id: "a", label: "A", types: [.any], cardButton: true)],
      problem: nil),
    CheckRow(
      name: "too many",
      actions: (0...HostActionCheck.maxCount).map { action("a\($0)", "A", [.any]) },
      problem: "$.actions: at most \(HostActionCheck.maxCount) actions"),
  ]

  @Test(arguments: checkRows)
  func theHelperChecksEachList(row: CheckRow) {
    #expect(HostActionCheck.problem(in: row.actions) == row.problem)
  }

  /// The text names the field and the rule only: an id or label the host
  /// chose never goes to the host's log in an error (AGENTS.md rule 7 keeps
  /// the habit; labels are not clipboard content, but the form is the same
  /// as SettingsCheck's).
  @Test func aProblemNeverRepeatsTheValue() {
    let problem = HostActionCheck.problem(in: [
      Self.action("secret-id", "Label", [.any]), Self.action("secret-id", "Label", [.any]),
    ])
    #expect(problem?.contains("secret-id") == false)
  }

  // MARK: the session

  func makeSession() -> HelperSession {
    HelperSession(status: {
      P.Status(
        clipCount: 0,
        permissions: P.Permissions(accessibility: .notGranted, screenRecording: .notGranted))
    })
  }

  func line(_ message: P.HostMessage) throws -> LineBuffer.Item {
    .line(try JSONEncoder().encode(message))
  }

  @Test func actionsSetIsAnsweredWithTheActionsNowInForce() throws {
    let session = makeSession()
    var seen: [[P.HostAction]] = []
    session.onActionsChange = { seen.append($0) }
    let actions = [
      Self.action("send-to-chat", "Send to chat", [.any]),
      Self.action("quick-note", "Quick note", [.text, .image]),
    ]

    let reply = session.receive(
      try line(.actionsSet(P.ActionsSetMessage(id: "r1", actions: actions))))

    #expect(reply == [.actions(P.ActionsMessage(replyTo: "r1", actions: actions))])
    #expect(session.actions == actions)
    #expect(seen == [actions])
  }

  @Test func aSessionStartsWithNoActions() {
    #expect(makeSession().actions == [])
  }

  @Test func theSameActionsAgainAreAnsweredButNotReported() throws {
    let session = makeSession()
    var changes = 0
    session.onActionsChange = { _ in changes += 1 }
    let actions = [Self.action("a", "A", [.any])]
    _ = session.receive(try line(.actionsSet(P.ActionsSetMessage(id: "r1", actions: actions))))
    let reply = session.receive(
      try line(.actionsSet(P.ActionsSetMessage(id: "r2", actions: actions))))
    #expect(reply == [.actions(P.ActionsMessage(replyTo: "r2", actions: actions))])
    #expect(changes == 1)
  }

  @Test func aBadListIsRefusedWholeAndTheOldOneStays() throws {
    let session = makeSession()
    var changes = 0
    let good = [Self.action("a", "A", [.any])]
    _ = session.receive(try line(.actionsSet(P.ActionsSetMessage(id: "r1", actions: good))))
    session.onActionsChange = { _ in changes += 1 }

    let reply = session.receive(
      try line(
        .actionsSet(
          P.ActionsSetMessage(id: "r2", actions: [Self.action("b", "", [.any])]))))

    #expect(
      reply == [
        .eventError(
          P.ErrorEventMessage(
            code: .badMessage, message: "$.actions[0].label: must have text", replyTo: "r2"))
      ])
    #expect(session.actions == good)
    #expect(changes == 0)
  }

  @Test func anActionsSetWithAnUnknownTypeIsABadMessageWithItsID() {
    let session = makeSession()
    let json =
      #"{"type":"actions.set","id":"r3","actions":[{"id":"a","label":"A","types":["sticker"]}]}"#
    let reply = session.receive(.line(Data(json.utf8)))
    guard case .eventError(let error) = reply.first else {
      Issue.record("expected an error, got \(reply)")
      return
    }
    #expect(error.code == .badMessage)
    #expect(error.replyTo == "r3")
    #expect(!error.message.contains("sticker"))
  }

  @Test func theActionsAnswerEncodesAsOneLine() {
    let data = HelperOutput.line(
      for: .actions(P.ActionsMessage(replyTo: "r1", actions: [Self.action("a", "A", [.any])])))
    let text = String(decoding: data, as: UTF8.self)
    #expect(text.hasPrefix(#"{"actions":"#))
    #expect(text.filter { $0 == "\n" }.count == 1)
  }
}
