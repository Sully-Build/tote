import AppKit
import SnapshotTesting
import SwiftUI
import Testing

@testable import ToteCore
@testable import ToteUI

/// What S16 adds to the shelf (BUILD_PLAN S16): the same shelf in two host
/// themes, the one-time notice, the host actions menu on a hovered card,
/// and a host with no quick note action. References live in
/// `__Snapshots__/HostLookSnapshotTests/`. Record on purpose only.
///
/// The fonts are ones every macOS since 10.x ships (Georgia, Avenir Next),
/// so the images do not depend on what the test Mac has installed.
@MainActor @Suite struct HostLookSnapshotTests {
  /// Two host looks far apart on every field, so each field shows.
  static let teal = HostTheme(
    ToteProtocol.Theme(accent: "#2a9d8f", fontFamily: "Georgia", cornerRadius: 4))
  static let coral = HostTheme(
    ToteProtocol.Theme(accent: "#e76f51", fontFamily: "Avenir Next", cornerRadius: 28))

  static let sendToChat = ShelfHostAction(id: "send-to-chat", label: "Send to chat", kinds: nil)
  static let quickNote = ShelfHostAction(
    id: "quick-note", label: "Quick note", kinds: [.text, .image])

  final class SeenLedger: NoticeLedger {
    func hasSeenFirstRunNotice() -> Bool { false }
    func markFirstRunNoticeSeen() {}
  }

  private func loaded(
    theme: HostTheme = .tote, actions: [ShelfHostAction] = [quickNote],
    items: [ShelfItem] = ShelfFixtures.items
  ) async -> ShelfModel {
    let model = ShelfModel(
      source: StaticShelfSource(items, categories: ShelfViewSnapshotTests.categories),
      now: { ShelfFixtures.now }, calendar: ShelfFixtures.calendar)
    model.theme = theme
    model.hostActions = actions
    model.opened()
    await model.settle()
    return model
  }

  private func assertShelf(
    _ model: ShelfModel, named name: String,
    screen: ScreenInfo = NotchViewSnapshotTests.notchScreen, style: NotchStyle = .notch
  ) {
    let geometry = NotchGeometry.make(for: screen, style: style)
    let cameraWidth = style == .notch ? geometry.outline(for: .closed).body.width : 0
    let view = NotchView(geometry: geometry, phase: .open) {
      ShelfView(model: model, cameraWidth: cameraWidth, resources: ShelfFixtures.resources)
    }
    .background(Color(white: 0.82))
    assertSnapshot(
      of: SnapshotRenderer.image(of: view, size: geometry.windowFrame.size),
      as: .image(precision: 1, perceptualPrecision: 0.98), named: name, testName: "host")
  }

  // MARK: two themes

  @Test func tealTheme() async {
    let model = await loaded(theme: Self.teal)
    model.handle(ShelfKeyPress(.right))
    assertShelf(model, named: "theme-teal")
  }

  @Test func coralTheme() async {
    let model = await loaded(theme: Self.coral)
    model.handle(ShelfKeyPress(.right))
    assertShelf(model, named: "theme-coral")
  }

  /// A family that is not installed draws in the system font, so this
  /// image must equal Tote's own look with the coral accent and radius.
  @Test func aMissingFontFallsBackToTheSystemFont() async {
    let theme = HostTheme(
      ToteProtocol.Theme(
        accent: "#e76f51", fontFamily: "Tote Test Font That Does Not Exist", cornerRadius: 28))
    let model = await loaded(theme: theme)
    model.handle(ShelfKeyPress(.right))
    assertShelf(model, named: "theme-missing-font")
  }

  // MARK: notice

  @Test func notice() async {
    let model = await loaded()
    model.offerFirstRunNotice(ledger: SeenLedger(), hostName: "Example")
    assertShelf(model, named: "notice")
  }

  @Test func noticeInTheCoralThemeOnThePill() async {
    let model = await loaded(theme: Self.coral)
    model.offerFirstRunNotice(ledger: SeenLedger(), hostName: nil)
    assertShelf(
      model, named: "notice-pill-coral", screen: NotchViewSnapshotTests.pillScreen, style: .pill)
  }

  // MARK: host actions

  @Test func aHoveredCardShowsTheActionsMenu() async {
    let model = await loaded(actions: [Self.sendToChat, Self.quickNote])
    model.hover(2, inside: true)
    assertShelf(model, named: "actions-hover")
  }

  @Test func noQuickNoteActionHidesTheQuickNoteButton() async {
    let model = await loaded(actions: [Self.sendToChat])
    assertShelf(model, named: "actions-no-quick-note")
  }

  @Test func cardsWithAndWithoutActions() {
    let resources = ShelfFixtures.resources
    let size = CGSize(
      width: resources.theme.cardSize.width + 16, height: resources.theme.cardSize.height + 16)
    let cases: [(String, ShelfItem, [ShelfHostAction])] = [
      ("card-text-actions", ShelfFixtures.items[1], [Self.sendToChat, Self.quickNote]),
      ("card-image-actions", ShelfFixtures.items[3], [Self.quickNote]),
      ("card-link-no-actions", ShelfFixtures.items[2], []),
    ]
    for (name, item, actions) in cases {
      let card = ShelfCard(item, now: ShelfFixtures.now, slot: QuickPasteSlot(digit: 2))
      let view = ShelfCardView(
        card: card, isSelected: false, showsButtons: true, resources: resources,
        actions: actions
      )
      .padding(8)
      .background(Color.black)
      assertSnapshot(
        of: SnapshotRenderer.image(of: view, size: size),
        as: .image(precision: 1, perceptualPrecision: 0.98), named: name, testName: "host")
    }
  }
}
