import AppKit
import SnapshotTesting
import SwiftUI
import Testing

@testable import ToteCore
@testable import ToteUI

/// The preview panel for each kind (BUILD_PLAN S11: text, long text, image,
/// file, link, colour, OCR text), plus loading, failed, a colour Tote
/// cannot read and an image with no picture. Built through `ShelfPreview`,
/// as the app builds it. References live in
/// `__Snapshots__/ShelfPreviewSnapshotTests/`. Record on purpose only.
@MainActor @Suite struct ShelfPreviewSnapshotTests {
  /// The 14-inch notch screen's preview frame (740 x 340).
  static var size: CGSize {
    NotchGeometry.make(for: NotchViewSnapshotTests.notchScreen, style: .notch).previewFrame!.size
  }

  static let categories = [
    ClipCategory(id: 1, name: "Brand", position: 0),
    ClipCategory(id: 2, name: "Replies", position: 1),
  ]

  static var picture: CGImage {
    NSBitmapImageRep(data: ShelfFixtures.picture)!.cgImage!
  }

  static func card(
    _ kind: ClipKind, _ text: String?, fileNames: [String] = [], fileCount: Int = 0
  ) -> ShelfCard {
    ShelfCard(
      ShelfItem(
        clip: ShelfFixtures.clip(1, kind, text, age: 60), fileNames: fileNames,
        fileCount: fileCount),
      now: ShelfFixtures.now, slot: nil)
  }

  static func text(_ text: String) -> ClipPreviewDetail {
    ClipPreviewDetail(text: text, textLength: text.unicodeScalars.count)
  }

  struct Case: CustomTestStringConvertible, Sendable {
    let name: String
    let preview: @MainActor @Sendable () -> ShelfPreview
    var testDescription: String { name }
  }

  static let longText: String = (1...400).map {
    "Line \($0): the shelf keeps every copy for thirty days, then lets it go."
  }.joined(separator: "\n")

  nonisolated static let cases: [Case] = [
    Case(name: "text") {
      let text = "Ship the shelf on Friday.\nThen the preview panel, then drag-out."
      return ShelfPreview(
        card: card(.text, text), detail: Self.text(text), failed: false, categories: categories)
    },
    Case(name: "long-text") {
      let shown = String(
        String.UnicodeScalarView(longText.unicodeScalars.prefix(PreviewLimits.text)))
      return ShelfPreview(
        card: card(.text, longText),
        detail: ClipPreviewDetail(text: shown, textLength: longText.unicodeScalars.count),
        failed: false, categories: categories)
    },
    Case(name: "code") {
      let code = "func greet(_ name: String) -> String {\n  \"Hello, \\(name)\"\n}"
      return ShelfPreview(
        card: card(.code, code), detail: Self.text(code), failed: false, categories: categories)
    },
    Case(name: "link") {
      let address = "https://www.example.com/docs/getting-started"
      var detail = Self.text(address)
      detail.linkTitle = "Getting started with Tote"
      return ShelfPreview(
        card: card(.link, address), detail: detail, failed: false, categories: categories)
    },
    Case(name: "color") {
      ShelfPreview(
        card: card(.color, "#E07A5F"), detail: Self.text("#E07A5F"), failed: false,
        categories: categories)
    },
    Case(name: "color-transparent") {
      ShelfPreview(
        card: card(.color, "rgba(61, 64, 91, 0.5)"), detail: Self.text("rgba(61, 64, 91, 0.5)"),
        failed: false, categories: categories)
    },
    Case(name: "color-unparsed") {
      ShelfPreview(
        card: card(.color, "brand blue"), detail: Self.text("brand blue"), failed: false,
        categories: categories)
    },
    Case(name: "image") {
      ShelfPreview(
        card: card(.image, nil),
        detail: ClipPreviewDetail(
          ocrState: .done,
          picture: PreviewPicture(
            image: picture, pixelWidth: 480, pixelHeight: 320,
            byteCount: ShelfFixtures.picture.count)),
        failed: false, categories: categories)
    },
    Case(name: "image-ocr") {
      let found = "Tote release plan\n1. Shelf\n2. Preview panel\n3. Drag-out\nShip on Friday"
      return ShelfPreview(
        card: card(.image, nil),
        detail: ClipPreviewDetail(
          ocrText: found, ocrLength: found.unicodeScalars.count, ocrState: .done,
          picture: PreviewPicture(
            image: picture, pixelWidth: 2880, pixelHeight: 1800, byteCount: 1_240_000)),
        failed: false, categories: categories)
    },
    Case(name: "image-missing") {
      ShelfPreview(
        card: card(.image, nil),
        detail: ClipPreviewDetail(
          ocrState: .pending,
          picture: PreviewPicture(image: nil, pixelWidth: nil, pixelHeight: nil, byteCount: 100)),
        failed: false, categories: categories)
    },
    Case(name: "files") {
      let names = ["Quarterly report.pdf", "Notes.txt", "Shelf sketch.png", "Budget 2027.numbers"]
      return ShelfPreview(
        card: card(.file, nil, fileNames: Array(names.prefix(3)), fileCount: 1_204),
        detail: ClipPreviewDetail(
          fileNames: names, fileCount: 1_204, folder: "/Users/ana/Documents/Tote planning"),
        failed: false, categories: categories)
    },
    Case(name: "loading") {
      ShelfPreview(
        card: card(.text, "Hello"), detail: nil, failed: false, categories: categories)
    },
    Case(name: "failed") {
      ShelfPreview(card: card(.text, "Hello"), detail: nil, failed: true, categories: categories)
    },
  ]

  @Test(arguments: cases)
  func preview(_ test: Case) {
    let view = ShelfPreviewView(preview: test.preview(), theme: ShelfTheme())
      .background(Color(white: 0.82))
    assertSnapshot(
      of: SnapshotRenderer.image(of: view, size: Self.size),
      as: .image(precision: 1, perceptualPrecision: 0.98), named: test.name, testName: "preview")
  }
}
