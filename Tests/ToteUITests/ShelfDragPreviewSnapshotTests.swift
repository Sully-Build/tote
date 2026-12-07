import AppKit
import SnapshotTesting
import SwiftUI
import Testing

@testable import ToteCore
@testable import ToteUI

/// The picture under the pointer while a card is dragged out (S13): the
/// card at `ShelfDragPreview.scale`, never with the selection outline or
/// the hover buttons, even when the dragged card was selected and hovered.
/// References live in `__Snapshots__/ShelfDragPreviewSnapshotTests/`.
/// Record on purpose only.
@MainActor @Suite struct ShelfDragPreviewSnapshotTests {
  static func card(
    _ kind: ClipKind, _ text: String?, app: String? = "com.example.notes",
    image: ShelfImage? = nil, files: [String] = [], fileCount: Int = 0
  ) -> ShelfCard {
    ShelfCard(
      ShelfItem(
        clip: ShelfFixtures.clip(1, kind, text, age: 60, app: app), image: image,
        fileNames: files, fileCount: fileCount),
      now: ShelfFixtures.now, slot: QuickPasteSlot(digit: 2))
  }

  static let cases: [(String, ShelfCard)] = [
    ("text", card(.text, "Packing list\n- charger\n- passport\n- the blue notebook")),
    ("image", card(.image, nil, app: nil, image: .data(ShelfFixtures.picture))),
    ("color", card(.color, "#5B8E7D", app: "com.example.design")),
    (
      "files",
      card(
        .file, nil, app: "com.apple.finder", files: ["Budget.numbers", "Map.pdf"], fileCount: 2)
    ),
  ]

  @Test func previews() {
    let resources = ShelfFixtures.resources
    let scale = ShelfDragPreview.scale
    let size = CGSize(
      width: resources.theme.cardSize.width * scale,
      height: resources.theme.cardSize.height * scale)
    for (name, card) in Self.cases {
      let view = ShelfDragPreview(card: card, resources: resources)
      assertSnapshot(
        of: SnapshotRenderer.image(of: view, size: size),
        as: .image(precision: 1, perceptualPrecision: 0.98), named: name)
    }
  }

  /// The live drag renders the preview with `ImageRenderer` (no window);
  /// it must give a picture of the preview's size.
  @Test func theLiveRendererDrawsThePreview() throws {
    let resources = ShelfFixtures.resources
    let renderer = ImageRenderer(
      content: ShelfDragPreview(card: Self.cases[0].1, resources: resources))
    renderer.scale = 2
    let image = try #require(renderer.nsImage)
    let scale = ShelfDragPreview.scale
    #expect(
      image.size
        == CGSize(
          width: resources.theme.cardSize.width * scale,
          height: resources.theme.cardSize.height * scale))
  }
}
