import Foundation
import Testing

@testable import ToteCore

/// The card's right-click menu with host actions (S16 review round 3):
/// which entries show, in what order, and that every host entry reaches the
/// host only through `ShelfModel.pick` and its guard (DESIGN.md decision 5).
/// The view only draws `ShelfCardMenu.items` and sends `choose`.
@MainActor @Suite struct ShelfCardMenuTests {
  nonisolated static let sendToChat = ShelfHostAction(
    id: "send-to-chat", label: "Send to chat", kinds: nil)
  nonisolated static let quickNote = ShelfHostAction(
    id: "quick-note", label: "Quick note", kinds: [.text, .image])
  nonisolated static let attach = ShelfHostAction(id: "attach", label: "Attach", kinds: [.file])

  let source = FakeShelfSource([
    ShelfModelTests.clip(1, "a note"),
    ShelfModelTests.clip(2, kind: .image),
    ShelfModelTests.clip(3, kind: .file),
    ShelfModelTests.clip(4, kind: .link),
  ])
  let model: ShelfModel
  let recorder = ShelfModelTests.ActionRecorder()

  init() {
    model = ShelfModel(
      source: source, now: { ShelfModelTests.now }, calendar: ShelfModelTests.calendar)
    model.onAction = { [recorder] in recorder.actions.append($0) }
  }

  private func open(with actions: [ShelfHostAction]) async {
    model.hostActions = actions
    model.opened()
    await model.settle()
  }

  struct Row: Sendable, CustomTestStringConvertible {
    let name: String
    let clip: Clip.ID
    let actions: [ShelfHostAction]
    let items: [ShelfCardMenu.Item]
    var testDescription: String { name }
  }

  nonisolated static let rows: [Row] = [
    Row(
      name: "text with two actions", clip: 1, actions: [sendToChat, quickNote, attach],
      items: [
        .host(sendToChat), .host(quickNote), .divider, .pasteAs, .divider, .pin(title: "Pin"),
        .favourite(title: "Add to Favorites"), .divider, .categories, .divider,
        .delete(title: "Delete"),
      ]),
    Row(
      name: "file in the host's order", clip: 3, actions: [attach, sendToChat],
      items: [
        .host(attach), .host(sendToChat), .divider, .pin(title: "Pin"),
        .favourite(title: "Add to Favorites"), .divider, .categories, .divider,
        .delete(title: "Delete"),
      ]),
    Row(
      name: "link with no action that fits", clip: 4, actions: [quickNote, attach],
      items: [
        .pasteAs, .divider, .pin(title: "Pin"), .favourite(title: "Add to Favorites"), .divider,
        .categories, .divider, .delete(title: "Delete"),
      ]),
    Row(
      name: "no host actions", clip: 2, actions: [],
      items: [
        .pin(title: "Pin"), .favourite(title: "Add to Favorites"), .divider, .categories,
        .divider, .delete(title: "Delete"),
      ]),
  ]

  @Test(arguments: rows)
  func theMenuListsTheCardsHostActionsFirstThenTheShelfEntries(row: Row) async {
    await open(with: row.actions)
    #expect(model.menu(for: row.clip)?.items == row.items)
    #expect(model.menu(for: row.clip)?.hostActions == model.actions(for: row.clip))
  }

  // MARK: paste as (audit finding 2)

  /// DESIGN.md section 2: paste as plain text, uppercase, lowercase or
  /// capitalised, as one "Paste As" group (chief-of-staff ruling: in the
  /// card menu, no new shortcut).
  @Test func aTextCardOffersEveryPasteVariantButTheOriginal() async {
    await open(with: [])
    #expect(
      model.menu(for: 1)?.pasteOptions == [
        .init(variant: .plainText, title: "Plain Text"),
        .init(variant: .uppercase, title: "Uppercase"),
        .init(variant: .lowercase, title: "Lowercase"),
        .init(variant: .capitalised, title: "Capitalized"),
      ])
  }

  /// A text variant of an image or a file writes nothing, so the menu does
  /// not offer one.
  @Test(arguments: [Clip.ID(2), 3])
  func anImageOrFileCardOffersNoPasteVariant(clip: Clip.ID) async {
    await open(with: [])
    #expect(model.menu(for: clip)?.pasteOptions == [])
    #expect(model.menu(for: clip)?.items.contains(.pasteAs) == false)
  }

  @Test func aPasteVariantPastesThatClipThatWayAndSelectsIt() async {
    await open(with: [])
    model.paste(4, as: .uppercase)
    #expect(recorder.actions == [.paste(4, as: .uppercase)])
    #expect(model.selection == 4)
  }

  @Test func aPasteVariantTheCardDoesNotOfferPastesNothing() async {
    await open(with: [])
    model.paste(2, as: .plainText)
    model.paste(99, as: .lowercase)
    #expect(recorder.actions.isEmpty)
  }

  @Test func aPasteVariantWhileTheNoticeShowsPastesNothing() async {
    model.offerFirstRunNotice(ledger: ShelfNoticeTests.FakeLedger(), hostName: nil)
    await open(with: [])
    model.paste(1, as: .plainText)
    #expect(recorder.actions.isEmpty)
  }

  @Test func aCardThatIsNotShownHasNoMenu() async {
    await open(with: [Self.sendToChat])
    #expect(model.menu(for: 99) == nil)
  }

  // MARK: choosing an entry

  @Test func aHostEntrySendsThatActionWithThatClip() async {
    await open(with: [Self.sendToChat, Self.quickNote])
    model.choose(.host(Self.quickNote), on: 2)
    #expect(recorder.actions == [.host(actionID: "quick-note", clipID: 2)])
    #expect(model.selection == 2)
  }

  /// The guard of `pick`: an entry from a menu drawn before the host
  /// changed its list, or for a kind the action does not take, sends
  /// nothing.
  @Test func aHostEntryTheCardDoesNotOfferNowSendsNothing() async {
    await open(with: [Self.sendToChat, Self.quickNote])
    let stale = model.menu(for: 1)
    model.hostActions = [Self.sendToChat]
    for item in stale?.items ?? [] where item == .host(Self.quickNote) {
      model.choose(item, on: 1)
    }
    model.choose(.host(Self.attach), on: 1)
    model.choose(.host(Self.sendToChat), on: 99)
    #expect(recorder.actions.isEmpty)
  }

  @Test func aHostEntryWhileTheNoticeShowsSendsNothing() async {
    model.offerFirstRunNotice(ledger: ShelfNoticeTests.FakeLedger(), hostName: nil)
    await open(with: [Self.sendToChat])
    model.choose(.host(Self.sendToChat), on: 1)
    #expect(recorder.actions.isEmpty)
  }

  /// The other side of the rule above (S16 review round 4): once the user
  /// clicked "Got it", a host entry sends again, also after the shelf opens
  /// again.
  @Test func aHostEntryAfterGotItSends() async {
    model.offerFirstRunNotice(ledger: ShelfNoticeTests.FakeLedger(), hostName: nil)
    await open(with: [Self.sendToChat])
    model.dismissNotice()
    model.choose(.host(Self.sendToChat), on: 1)
    model.opened()
    await model.settle()
    model.choose(.host(Self.sendToChat), on: 2)

    #expect(model.notice == nil)
    #expect(
      recorder.actions == [
        .host(actionID: "send-to-chat", clipID: 1), .host(actionID: "send-to-chat", clipID: 2),
      ])
  }

  @Test func pinAndFavouriteEntriesWriteAndSendNothingToTheHost() async {
    await open(with: [Self.sendToChat])
    model.choose(.pin(title: "Pin"), on: 1)
    model.choose(.favourite(title: "Add to Favorites"), on: 1)
    model.choose(.divider, on: 1)
    model.choose(.pasteAs, on: 1)
    model.choose(.categories, on: 1)
    await model.settle()
    #expect(model.menu(for: 1)?.pinTitle == "Unpin")
    #expect(model.menu(for: 1)?.favouriteTitle == "Remove from Favorites")
    #expect(recorder.actions.isEmpty)
  }
}
