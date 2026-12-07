import AppKit
import SnapshotTesting
import SwiftUI
import Testing

@testable import ToteCore
@testable import ToteUI

/// Every card type and state (BUILD_PLAN S10; AGENTS.md testing rules):
/// each kind plain, then hover, selected, both, a favourite, and a card fed
/// the worst text a clip can hold. References live in
/// `__Snapshots__/ShelfCardSnapshotTests/`. Record on purpose only.
@MainActor @Suite struct ShelfCardSnapshotTests {
  struct Case {
    let name: String
    let item: ShelfItem
    var slot: QuickPasteSlot? = QuickPasteSlot(digit: 2)
    var selected = false
    var hovered = false
  }

  static func item(
    _ kind: ClipKind, _ text: String?, app: String? = "com.example.notes",
    favourite: Bool = false, pinned: Bool = false, image: ShelfImage? = nil,
    files: [String] = [], fileCount: Int = 0
  ) -> ShelfItem {
    var clip = ShelfFixtures.clip(1, kind, text, age: 60, app: app, favourite: favourite)
    clip.isPinned = pinned
    return ShelfItem(clip: clip, image: image, fileNames: files, fileCount: fileCount)
  }

  static let longWord = String(repeating: "Supercalifragilistic", count: 20)

  static let cases: [Case] = [
    Case(
      name: "text",
      item: item(
        .text,
        "Dear Ana,\nThanks for the call today. The notes are below.\n\n- Ship S10\n- Then S11")),
    Case(
      name: "code",
      item: item(.code, "struct Card {\n    let id: Int\n    var title: String\n}\n")),
    Case(
      name: "json",
      item: item(.json, "{\n  \"name\": \"Tote\",\n  \"tags\": [\"clip\", \"notch\"]\n}")),
    Case(
      name: "link",
      item: item(
        .link, "https://www.example.com/docs/getting-started?ref=shelf", app: "com.example.browser")
    ),
    Case(name: "color", item: item(.color, "#81B29A", app: "com.example.design")),
    Case(name: "color-transparent", item: item(.color, "#FF000080", app: "com.example.design")),
    Case(name: "color-unparsed", item: item(.color, "papayawhip")),
    Case(name: "image", item: item(.image, nil, app: nil, image: .data(ShelfFixtures.picture))),
    Case(name: "image-missing", item: item(.image, nil, app: nil)),
    Case(
      name: "file",
      item: item(.file, nil, app: "com.apple.finder", files: ["Invoice.pdf"], fileCount: 1)),
    Case(
      name: "files",
      item: item(
        .file, nil, app: "com.apple.finder", files: ["a.png", "b.png", "c.png"], fileCount: 12)),
    // States.
    Case(name: "text-selected", item: item(.text, "Selected card"), selected: true),
    Case(name: "color-hover", item: item(.color, "#E07A5F"), hovered: true),
    Case(
      name: "image-selected-hover", item: item(.image, nil, image: .data(ShelfFixtures.picture)),
      selected: true, hovered: true),
    Case(name: "favourite", item: item(.color, "#3D405B", favourite: true)),
    Case(
      name: "favourite-hover", item: item(.link, "https://example.com", favourite: true),
      hovered: true),
    // S12: pinned cards carry a pin; hovered, the buttons take the corner.
    Case(name: "pinned", item: item(.text, "Kept forever: the release checklist.", pinned: true)),
    Case(
      name: "pinned-favourite",
      item: item(.color, "#3D405B", favourite: true, pinned: true)),
    // Worst case: one unbroken word far wider than the card, no app, the
    // tenth badge.
    Case(
      name: "worst-link",
      item: item(.link, "https://" + longWord + ".example.com/" + longWord, app: nil),
      slot: QuickPasteSlot(digit: 0)),
    Case(name: "worst-text", item: item(.text, longWord + "\n" + longWord), slot: nil),
    Case(name: "worst-title", item: item(.color, longWord), slot: QuickPasteSlot(digit: 0)),
    Case(
      name: "worst-files",
      item: item(.file, nil, app: "com.apple.finder", files: [longWord + ".pdf"], fileCount: 10_000)
    ),
  ]

  @Test func cards() {
    let resources = ShelfFixtures.resources
    let size = CGSize(
      width: resources.theme.cardSize.width + 16, height: resources.theme.cardSize.height + 16)
    for test in Self.cases {
      let card = ShelfCard(test.item, now: ShelfFixtures.now, slot: test.slot)
      let view = ShelfCardView(
        card: card, isSelected: test.selected, showsButtons: test.hovered, resources: resources
      )
      .padding(8)
      .background(Color.black)
      assertSnapshot(
        of: SnapshotRenderer.image(of: view, size: size),
        as: .image(precision: 1, perceptualPrecision: 0.98), named: test.name)
    }
  }
}
