import AppKit
import SnapshotTesting
import SwiftUI
import Testing

@testable import ToteCore
@testable import ToteUI

/// Tote's own black card menu (item R4a). Each image is a patch of a fake
/// screen with every open level drawn where `ToteMenuLayout` puts it, so
/// the images check the layout (submenu beside its row, the flip at the
/// right edge) as well as the drawing. References live in
/// `__Snapshots__/ToteMenuSnapshotTests/`. Record on purpose only.
@MainActor @Suite struct ToteMenuSnapshotTests {
  static let screen = CGRect(x: 0, y: 0, width: 1512, height: 982)

  /// A patch of the screen, drawn on black like the notch around it, and
  /// each level at its frame (AppKit y-up turned to SwiftUI y-down).
  struct Scene: View {
    let levels: [ToteMenuLevel]
    let frames: [CGRect]
    let patch: CGRect
    let theme: ShelfTheme
    let radius: CGFloat
    /// A grey stand-in for the control the menu opens from (R4b), so the
    /// image shows where the menu sits against it.
    var control: CGRect? = nil

    var body: some View {
      ZStack(alignment: .topLeading) {
        Color(white: 0.2)
        if let control {
          Capsule()
            .fill(Color(white: 0.4))
            .frame(width: control.width, height: control.height)
            .offset(x: control.minX - patch.minX, y: patch.maxY - control.maxY)
        }
        ForEach(Array(frames.enumerated()), id: \.offset) { index, frame in
          ToteMenuLevelView(
            level: levels[index], theme: theme, cornerRadius: radius, width: frame.width
          )
          .frame(width: frame.width, height: frame.height, alignment: .topLeading)
          .offset(x: frame.minX - patch.minX, y: patch.maxY - frame.maxY)
        }
      }
      .frame(width: patch.width, height: patch.height, alignment: .topLeading)
    }
  }

  private func image(
    _ state: ToteMenuState<some Sendable & Equatable>, anchor: CGRect, patch: CGRect,
    host: HostTheme = .tote, alignment: ToteMenuAlignment = .leading, drawsControl: Bool = false
  ) -> NSImage {
    let theme = ShelfTheme(host: host)
    let radius = ToteMenuMetrics.cornerRadius(host: host.cornerRadius)
    let levels = state.levels
    let widths = levels.map { ToteMenuWindows.measure($0, theme: theme, cornerRadius: radius) }
    let frames = ToteMenuLayout.frames(
      of: levels, widths: widths, anchor: anchor, screen: Self.screen, alignment: alignment)
    return SnapshotRenderer.image(
      of: Scene(
        levels: levels, frames: frames, patch: patch, theme: theme, radius: radius,
        control: drawsControl ? anchor : nil),
      size: patch.size)
  }

  private func assert(_ image: NSImage, named name: String) {
    assertSnapshot(
      of: image, as: .image(precision: 1, perceptualPrecision: 0.98), named: name,
      testName: "menu")
  }

  /// The text card's menu from a real shelf: two host actions first.
  private func cardMenu(highlights: [Int?] = [nil], canDelete: Bool = false) async throws
    -> ToteMenuState<ShelfCardMenu.Command>
  {
    let model = ShelfModel(
      source: StaticShelfSource(ShelfFixtures.items, categories: ShelfViewSnapshotTests.categories),
      deleter: canDelete ? ShelfUndoBarSnapshotTests.Deleter() : nil,
      now: { ShelfFixtures.now }, calendar: ShelfFixtures.calendar)
    model.hostActions = [HostButtonSnapshotTests.chat, HostButtonSnapshotTests.quickNote]
    model.opened()
    await model.settle()
    let menu = try #require(model.menu(for: 2)).toteMenu
    return ToteMenuState(menu: menu, highlights: highlights)
  }

  static let anchor = CGRect(x: 420, y: 900, width: 0, height: 0)
  static let patch = CGRect(x: 400, y: 560, width: 460, height: 360)

  /// The top level: Send to chat, Quick note, Paste As, Pin, Favorite,
  /// Categories, with separators; nothing lit (opened by the pointer).
  @Test func theCardMenu() async throws {
    let state = try await cardMenu()
    #expect(state.menu.items.first?.title == "Send to chat")
    assert(image(state, anchor: Self.anchor, patch: Self.patch), named: "card-top")
  }

  /// Paste As open to the right of its row, Uppercase lit in it.
  @Test func pasteAsOpen() async throws {
    let state = try await cardMenu(highlights: [3, 1])
    #expect(state.levels[0].rows[3].title == "Paste As")
    assert(image(state, anchor: Self.anchor, patch: Self.patch), named: "paste-as-open")
  }

  /// Categories open with ticks on the clip's categories, and "New
  /// Category…" after a separator.
  @Test func categoriesWithTicks() {
    let menu = ShelfCardMenu(
      pinTitle: "Pin", favouriteTitle: "Add to Favorites",
      categories: [
        .init(id: 1, name: "Brand", color: .teal, isMember: true),
        .init(id: 2, name: "Replies", color: nil, isMember: false),
        .init(id: 3, name: "Snippets", color: .orange, isMember: true),
      ]
    ).toteMenu
    let state = ToteMenuState(menu: menu, highlights: [3, 1])
    #expect(state.levels[0].rows[3].title == "Categories")
    assert(
      image(state, anchor: Self.anchor, patch: CGRect(x: 400, y: 640, width: 460, height: 280)),
      named: "categories-checked")
  }

  /// A disabled row (grey, skipped by the keys) and a destructive row in
  /// red, as R6's Delete will draw; the lit row in Tote's blue.
  @Test func disabledAndDestructiveRows() {
    let menu = ToteMenu<String>([
      .action("Copy", "copy"),
      .action("Paste", "paste", isEnabled: false),
      .action("Pin", "pin"),
      .separator,
      .action("Delete", "delete", role: .destructive),
    ])
    let state = ToteMenuState(menu: menu, highlights: [2])
    assert(
      image(state, anchor: Self.anchor, patch: CGRect(x: 400, y: 740, width: 240, height: 180)),
      named: "disabled-item")
  }

  /// A host theme: coral accent with its text colour, Avenir Next, and the
  /// host's 28 pt radius capped at 12 for the menu.
  @Test func aLitRowInTheHostsTheme() async throws {
    let state = try await cardMenu(highlights: [5])
    assert(
      image(state, anchor: Self.anchor, patch: Self.patch, host: HostLookSnapshotTests.coral),
      named: "theme-coral-lit")
  }

  /// A square host theme (radius 4) with a teal accent.
  @Test func aSquareHostTheme() async throws {
    let state = try await cardMenu(highlights: [6])
    assert(
      image(state, anchor: Self.anchor, patch: Self.patch, host: HostLookSnapshotTests.teal),
      named: "theme-teal-lit")
  }

  /// R6's Delete in Tote's menu (merge with main): last, after its own
  /// separator, in red; Pin lit.
  @Test func theDeleteRow() async throws {
    let state = try await cardMenu(highlights: [5], canDelete: true)
    #expect(state.levels[0].rows.last?.title == "Delete")
    #expect(state.levels[0].rows.last?.isDestructive == true)
    #expect(state.levels[0].rows.dropLast().last?.kind == .separator)
    assert(
      image(state, anchor: Self.anchor, patch: CGRect(x: 400, y: 520, width: 460, height: 400)),
      named: "card-delete")
  }

  /// Opened near the right edge of the screen: the menu lines up to the
  /// left of the point, and Categories opens on its left side.
  @Test func theSubmenuFlipsAtTheRightEdge() async throws {
    let state = try await cardMenu(highlights: [8, 1])
    #expect(state.levels[0].rows[8].title == "Categories")
    let anchor = CGRect(x: 1500, y: 900, width: 0, height: 0)
    let patch = CGRect(x: 1052, y: 560, width: 460, height: 360)
    assert(image(state, anchor: anchor, patch: patch), named: "flipped-right-edge")
  }

  // MARK: - The other menus (R4b)

  /// A control 60 x 28 pt (a chip or a preview button): the menu opens
  /// 4 pt under it, left edges lined up.
  static let control = CGRect(x: 420, y: 880, width: 60, height: 28)

  /// The types chip's menu under the chip (drawn grey): All types, a
  /// separator, every kind; Links ticked (it filters the cards, user
  /// decision FINAL), Images lit.
  @Test func theTypesChipMenu() {
    let state = ToteMenuState(menu: ControlMenu.types(checking: .link), highlights: [4])
    #expect(state.levels[0].rows[4].title == "Images")
    #expect(state.levels[0].rows.filter(\.isChecked).map(\.title) == ["Links"])
    assert(
      image(
        state, anchor: Self.control, patch: CGRect(x: 400, y: 640, width: 240, height: 270),
        drawsControl: true),
      named: "types-chip")
  }

  /// A category chip's right-click menu at the pointer: Edit…, Delete…;
  /// Edit… lit.
  @Test func aCategoryChipMenu() {
    let state = ToteMenuState(menu: ControlMenu.category(1), highlights: [0])
    assert(
      image(state, anchor: Self.anchor, patch: CGRect(x: 400, y: 800, width: 240, height: 120)),
      named: "category-chip")
  }

  /// The preview's "Send to the app" menu under its 28 pt "…" button
  /// (drawn grey), right edges lined up so it stays over the preview (UI
  /// review 1), in a host's theme (coral, Avenir Next): the actions past
  /// the two buttons; the second lit.
  @Test func thePreviewSendToTheAppMenu() {
    let actions = [
      HostButtonSnapshotTests.chat, HostButtonSnapshotTests.quickNote,
      ShelfHostAction(id: "send-to-notes", label: "Send to notes", kinds: nil),
      ShelfHostAction(id: "send-to-task", label: "Make a task", kinds: nil),
    ]
    let menu = ControlMenu.previewActions(PreviewHostActions.more(actions), on: 1)
    let state = ToteMenuState(menu: menu, highlights: [1])
    #expect(state.levels[0].rows.map(\.title) == ["Send to notes", "Make a task"])
    let button = CGRect(x: 600, y: 880, width: 28, height: 28)
    assert(
      image(
        state, anchor: button, patch: CGRect(x: 400, y: 780, width: 240, height: 140),
        host: HostLookSnapshotTests.coral, alignment: .trailing, drawsControl: true),
      named: "preview-send-to-app")
  }

  /// The preview's "Move to category" menu under the folder button: the
  /// clip's own category ticked; nothing lit.
  @Test func thePreviewCategoryMenu() {
    let preview = ShelfPreview(
      card: ShelfCard(
        ShelfItem(clip: ShelfFixtures.clip(1, .text, "a note", age: 60)), now: ShelfFixtures.now,
        slot: nil),
      detail: ClipPreviewDetail(text: "a note", textLength: 6, categoryIDs: [2]), failed: false,
      categories: ShelfViewSnapshotTests.categories)
    let state = ToteMenuState(menu: ControlMenu.previewCategories(preview), highlights: [nil])
    #expect(state.levels[0].rows.map(\.isChecked) == [false, true, false])
    assert(
      image(state, anchor: Self.control, patch: CGRect(x: 400, y: 740, width: 240, height: 160)),
      named: "preview-categories")
  }
}
