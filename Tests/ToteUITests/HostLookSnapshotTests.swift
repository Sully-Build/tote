import AppKit
import SnapshotTesting
import SwiftUI
import Testing

@testable import ToteCore
@testable import ToteUI

/// What S16 adds to the shelf (BUILD_PLAN S16): the same shelf in two host
/// themes, the one-time notice, a hovered card whose menu holds the host
/// actions, and a host with no quick note action. References live in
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
    let view = NotchView(geometry: geometry, phase: .open, size: model.size) {
      ShelfView(model: model, cameraWidth: cameraWidth, resources: ShelfFixtures.resources)
    }
    .background(Color(white: 0.82))
    assertSnapshot(
      of: SnapshotRenderer.image(of: view, size: geometry.canvas(for: model.size).size),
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

  /// The longest host name the notice takes (40 characters) in a wide
  /// font, on the pill, which is the shortest panel (UI review 1, item 2).
  @Test func noticeWithTheLongestHostNameOnThePill() async {
    let theme = HostTheme(
      ToteProtocol.Theme(accent: "#2a9d8f", fontFamily: "Georgia", cornerRadius: 16))
    let model = await loaded(theme: theme)
    let name = "Example Workspace for Long Product Names"
    #expect(name.count == ShelfNotice.hostNameMaxLength)
    model.offerFirstRunNotice(ledger: SeenLedger(), hostName: name)
    assertShelf(
      model, named: "notice-pill-long-name", screen: NotchViewSnapshotTests.pillScreen,
      style: .pill)
  }

  /// A pale accent: "Got it" turns black (UI review 1, item 1).
  @Test func noticeWithALightAccent() async {
    let model = await loaded(theme: HostTheme(ToteProtocol.Theme(accent: "#ffd60a")))
    model.offerFirstRunNotice(ledger: SeenLedger(), hostName: "Example")
    assertShelf(model, named: "notice-light-accent")
  }

  /// A dark accent: the selected card keeps Tote's blue outline.
  @Test func darkAccentKeepsAVisibleOutline() async {
    let model = await loaded(theme: HostTheme(ToteProtocol.Theme(accent: "#1c1c1e")))
    model.handle(ShelfKeyPress(.right))
    assertShelf(model, named: "theme-dark-accent")
  }

  /// A symbol font is installed but has no letters: the system font.
  @Test func aSymbolFontFallsBackToTheSystemFont() {
    #expect(!ShelfTheme.isUsable("Zapf Dingbats"))
    #expect(ShelfTheme.isUsable("Georgia"))
    #expect(!ShelfTheme.isUsable("Tote Test Font That Does Not Exist"))
    let theme = ShelfTheme(host: HostTheme(ToteProtocol.Theme(fontFamily: "Zapf Dingbats")))
    #expect(theme.fontFamily == nil)
  }

  // MARK: with S12's expanded view and category editor

  @Test func expandedGridInTheCoralTheme() async {
    let model = await loaded(theme: Self.coral)
    model.use(.expand)
    model.handle(ShelfKeyPress(.right))
    assertShelf(model, named: "expanded-coral")
  }

  @Test func noticeInTheExpandedView() async {
    let model = await loaded(theme: Self.teal)
    model.use(.expand)
    model.offerFirstRunNotice(ledger: SeenLedger(), hostName: "Example")
    assertShelf(model, named: "expanded-notice")
  }

  /// The category editor's main button keeps readable text on a pale
  /// accent, in the host font.
  @Test func categoryEditorWithALightAccent() async {
    let model = await loaded(
      theme: HostTheme(ToteProtocol.Theme(accent: "#ffd60a", fontFamily: "Avenir Next")))
    model.newCategory()
    assertShelf(model, named: "editor-light-accent")
  }

  // MARK: host actions

  /// The actions are in the card menu that the three dots open (R3; the
  /// S16 send button is gone).
  @Test func aHoveredCardShowsTheThreeDotsForTheActionsMenu() async {
    let model = await loaded(actions: [Self.sendToChat, Self.quickNote])
    model.hover(2, inside: true)
    assertShelf(model, named: "actions-hover")
  }

  @Test func noQuickNoteActionHidesTheQuickNoteButton() async {
    let model = await loaded(actions: [Self.sendToChat])
    assertShelf(model, named: "actions-no-quick-note")
  }

  /// The preview panel offers the clip's host actions right of the type
  /// chip: two as labelled buttons, the rest behind "more" (S16 after S11).
  @Test func previewWithHostActions() {
    let text = "Ship the shelf on Friday.\nThen the preview panel, then drag-out."
    let preview = ShelfPreview(
      card: ShelfPreviewSnapshotTests.card(.text, text),
      detail: ShelfPreviewSnapshotTests.text(text), failed: false,
      categories: ShelfPreviewSnapshotTests.categories)
    let attach = ShelfHostAction(id: "attach", label: "Attach to ticket", kinds: nil)
    for (name, theme, actions) in [
      ("preview-actions", HostTheme.tote, [Self.sendToChat, Self.quickNote, attach]),
      ("preview-actions-coral", Self.coral, [Self.sendToChat]),
    ] {
      let view = ShelfPreviewView(
        preview: preview, theme: ShelfTheme(host: theme), actions: actions)
      assertSnapshot(
        of: SnapshotRenderer.image(of: view, size: ShelfPreviewSnapshotTests.size),
        as: .image(precision: 1, perceptualPrecision: 0.98), named: name, testName: "host")
    }
  }

  @Test func cardsWithAndWithoutActions() {
    let resources = ShelfFixtures.resources
    let size = CGSize(
      width: resources.theme.cardSize.width + 16, height: resources.theme.cardSize.height + 16)
    // Since R3 a card's host actions are in its menu only (no send button),
    // so a card draws the same with and without them: eye and star here.
    // The three dots that open that menu are in `MoreButtonSnapshotTests`.
    let cases: [(String, ShelfItem)] = [
      ("card-text-actions", ShelfFixtures.items[1]),
      ("card-image-actions", ShelfFixtures.items[3]),
      ("card-link-no-actions", ShelfFixtures.items[2]),
    ]
    for (name, item) in cases {
      let card = ShelfCard(item, now: ShelfFixtures.now, slot: QuickPasteSlot(digit: 2))
      let view = ShelfCardView(
        card: card, isSelected: false, showsButtons: true, resources: resources
      )
      .padding(8)
      .background(Color.black)
      assertSnapshot(
        of: SnapshotRenderer.image(of: view, size: size),
        as: .image(precision: 1, perceptualPrecision: 0.98), named: name, testName: "host")
    }
  }
}
