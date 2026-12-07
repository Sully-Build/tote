import Foundation
import Testing

@testable import ToteCore

/// Host actions and the host theme in the shelf model (BUILD_PLAN S16):
/// which actions each card offers, what a pick sends, the quick note
/// button, and the theme the views draw.
@MainActor @Suite struct ShelfHostActionModelTests {
  typealias P = ToteProtocol

  let source = FakeShelfSource([
    ShelfModelTests.clip(1, "a note"),
    ShelfModelTests.clip(2, kind: .image),
    ShelfModelTests.clip(3, kind: .file),
    ShelfModelTests.clip(4, kind: .link),
  ])
  let model: ShelfModel
  let recorder = ShelfModelTests.ActionRecorder()
  var actions: [ShelfAction] { recorder.actions }

  static let sendToChat = ShelfHostAction(id: "send-to-chat", label: "Send to chat", kinds: nil)
  static let quickNote = ShelfHostAction(
    id: "quick-note", label: "Quick note", kinds: [.text, .image])
  static let attach = ShelfHostAction(id: "attach", label: "Attach", kinds: [.file])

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

  @Test func eachCardOffersTheActionsForItsKindInTheHostsOrder() async {
    await open(with: [Self.sendToChat, Self.quickNote, Self.attach])
    #expect(model.actions(for: 1).map(\.id) == ["send-to-chat", "quick-note"])
    #expect(model.actions(for: 2).map(\.id) == ["send-to-chat", "quick-note"])
    #expect(model.actions(for: 3).map(\.id) == ["send-to-chat", "attach"])
    #expect(model.actions(for: 4).map(\.id) == ["send-to-chat"])
  }

  @Test func noHostActionsMeansNoneOnAnyCard() async {
    await open(with: [])
    for id in Clip.ID(1)...4 { #expect(model.actions(for: id).isEmpty) }
  }

  @Test func aCardThatIsNotShownOffersNothing() async {
    await open(with: [Self.sendToChat])
    #expect(model.actions(for: 99).isEmpty)
  }

  @Test func aPickAsksTheHelperToSendThatActionWithThatClip() async {
    await open(with: [Self.sendToChat, Self.attach])
    model.pick(Self.sendToChat.id, on: 2)
    model.pick(Self.attach.id, on: 3)
    #expect(
      actions == [.host(actionID: "send-to-chat", clipID: 2), .host(actionID: "attach", clipID: 3)])
  }

  /// A menu drawn before the host changed its list, or for a kind the action
  /// does not take, must not send the host a clip it did not ask for.
  @Test func aPickOfAnActionTheCardDoesNotOfferSendsNothing() async {
    await open(with: [Self.sendToChat, Self.attach])
    model.pick(Self.attach.id, on: 1)
    model.pick("gone", on: 1)
    model.pick(Self.sendToChat.id, on: 99)
    #expect(actions.isEmpty)
  }

  @Test func aPickSelectsTheCard() async {
    await open(with: [Self.sendToChat])
    model.pick(Self.sendToChat.id, on: 3)
    #expect(model.selection == 3)
  }

  // MARK: quick note

  @Test func theQuickNoteButtonShowsOnlyWhenTheHostHasAQuickNoteAction() async {
    await open(with: [Self.sendToChat])
    #expect(!model.showsQuickNote)
    model.hostActions = [Self.sendToChat, Self.quickNote]
    #expect(model.showsQuickNote)
  }

  @Test func quickNoteSendsTheSelectedClipToTheHostsQuickNoteAction() async {
    await open(with: [Self.sendToChat, Self.quickNote])
    model.use(.quickNote)
    model.perform(.move(.next))
    model.use(.quickNote)
    #expect(
      actions == [
        .host(actionID: "quick-note", clipID: 1), .host(actionID: "quick-note", clipID: 2),
      ])
  }

  @Test func quickNoteDoesNothingForAKindItDoesNotTake() async {
    await open(with: [Self.quickNote])
    model.perform(.move(.next))
    model.perform(.move(.next))
    #expect(model.selection == 3)
    model.use(.quickNote)
    #expect(actions.isEmpty)
  }

  @Test func quickNoteDoesNothingWithoutASelectionOrAHostAction() async {
    source.set(clips: [])
    await open(with: [Self.quickNote])
    model.use(.quickNote)
    model.hostActions = []
    source.set(clips: [ShelfModelTests.clip(1)])
    model.refresh()
    await model.settle()
    model.use(.quickNote)
    #expect(actions.isEmpty)
  }

  @Test func otherToolsStillGoToTheHelperAsTools() async {
    await open(with: [Self.quickNote])
    model.use(.textCapture)
    model.use(.colorPicker)
    #expect(actions == [.tool(.textCapture), .tool(.colorPicker)])
  }

  // MARK: theme and settings from the host

  @Test func theModelStartsWithTotesLook() {
    #expect(model.theme == .tote)
  }

  @Test func shelfSettingsComeFromTheHostSettings() {
    var settings = P.Settings.defaults
    #expect(ShelfSettings(settings) == ShelfSettings(clickAction: .paste, canPaste: true))
    settings.clickAction = .copy
    #expect(ShelfSettings(settings) == ShelfSettings(clickAction: .copy, canPaste: true))
  }

  @Test func theHostsActionsBecomeShelfActions() {
    let list = ShelfHostAction.list(
      [
        P.HostAction(id: "send-to-chat", label: "Send to chat", types: [.any]),
        P.HostAction(id: "quick-note", label: "Quick note", types: [.text, .image]),
      ], symbols: CardButtonTests.FakeSymbols())
    #expect(list == [Self.sendToChat, Self.quickNote])
  }
}
