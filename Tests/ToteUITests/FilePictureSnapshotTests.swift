import AppKit
import SnapshotTesting
import SwiftUI
import Testing

@testable import ToteCore
@testable import ToteUI

/// Item R8: file cards with a picture of the file, the stack sign, a
/// folder's icon, the missing-file fallback, the expanded view, and the
/// preview panel with the larger picture. The pictures are drawn in code
/// by `SnapshotFilePictures`; Quick Look never runs. References live in
/// `__Snapshots__/FilePictureSnapshotTests/`. Record on purpose only.
@MainActor @Suite struct FilePictureSnapshotTests {
  static let photo = URL(fileURLWithPath: "/Users/ana/Pictures/Hill.png")
  static let pdf = URL(fileURLWithPath: "/Users/ana/Documents/Invoice.pdf")
  static let folder = URL(fileURLWithPath: "/Users/ana/Projects")
  static let gone = URL(fileURLWithPath: "/Users/ana/Moved.pdf")

  /// A file picture source whose pictures are already made: `current`
  /// answers in the first frame, as for a card scrolled back into view.
  static func pictures() async -> FilePictures {
    let pictures = FilePictures(maker: SnapshotFilePictures(), sleep: neverFires)
    for url in [photo, pdf, folder, gone] {
      _ = await pictures.load(url, size: .card, clipID: 1)
    }
    return pictures
  }

  static func resources(_ pictures: FilePictures) -> ShelfResources {
    var resources = ShelfFixtures.resources
    resources.filePictures = pictures
    return resources
  }

  static func item(
    _ id: Clip.ID = 1, url: URL?, names: [String], count: Int, age: TimeInterval = 60
  ) -> ShelfItem {
    ShelfItem(
      clip: ShelfFixtures.clip(id, .file, nil, age: age, app: "com.apple.finder"),
      fileNames: names, fileCount: count, firstFileURL: url)
  }

  struct Case {
    let name: String
    let item: ShelfItem
    var selected = false
  }

  static let cases: [Case] = [
    Case(name: "file-photo", item: item(url: photo, names: ["Hill.png"], count: 1)),
    Case(name: "file-pdf", item: item(url: pdf, names: ["Invoice.pdf"], count: 1)),
    Case(
      name: "files-stack",
      item: item(url: photo, names: ["Hill.png", "Invoice.pdf", "Notes.txt"], count: 3)),
    Case(name: "folder", item: item(url: folder, names: ["Projects"], count: 1)),
    Case(
      name: "folder-stack", item: item(url: folder, names: ["Projects", "a.txt"], count: 2)),
    Case(
      name: "files-stack-selected",
      item: item(url: pdf, names: ["Invoice.pdf", "b.pdf"], count: 2), selected: true),
    // Worst case: the first of 10,000+ files, with a name far wider than
    // the card.
    Case(
      name: "worst-files-stack",
      item: item(
        url: pdf, names: [ShelfCardSnapshotTests.longWord + ".pdf"],
        count: PreviewLimits.fileCountCap + 1)),
  ]

  private func render(_ card: ShelfCard, resources: ShelfResources, selected: Bool = false)
    -> NSImage
  {
    let size = CGSize(
      width: resources.theme.cardSize.width + 16, height: resources.theme.cardSize.height + 16)
    let view = ShelfCardView(
      card: card, isSelected: selected, showsButtons: false, resources: resources
    )
    .padding(8)
    .background(Color.black)
    return SnapshotRenderer.image(of: view, size: size)
  }

  private func assert(_ image: NSImage, named name: String) {
    assertSnapshot(
      of: image, as: .image(precision: 1, perceptualPrecision: 0.98), named: name,
      testName: "cards")
  }

  @Test func cards() async {
    let resources = Self.resources(await Self.pictures())
    for test in Self.cases {
      let card = ShelfCard(test.item, now: ShelfFixtures.now, slot: QuickPasteSlot(digit: 2))
      assert(render(card, resources: resources, selected: test.selected), named: test.name)
    }
  }

  /// A moved or deleted file keeps today's look, pixel for pixel: the
  /// same card with no picture source at all.
  @Test func aMissingFileLooksLikeTodaysFileCard() async {
    let pictures = await Self.pictures()
    #expect(pictures.current(Self.gone, size: .card) == .missing)
    for (names, count) in [(["Moved.pdf"], 1), (["Moved.pdf", "b.png", "c.png"], 12)] {
      let item = Self.item(url: Self.gone, names: names, count: count)
      let card = ShelfCard(item, now: ShelfFixtures.now, slot: QuickPasteSlot(digit: 2))
      let missing = render(card, resources: Self.resources(pictures))
      let today = render(card, resources: ShelfFixtures.resources)
      #expect(missing.tiffRepresentation == today.tiffRepresentation)
      assert(missing, named: count == 1 ? "file-missing" : "files-missing")
    }
  }

  /// Hover on a stack: the host's buttons, eye, star and three dots read
  /// over the picture; the count capsule steps aside for them.
  @Test func aHoveredStackShowsTheFullRow() async throws {
    let items = [
      Self.item(1, url: Self.photo, names: ["Hill.png", "Invoice.pdf"], count: 2),
      Self.item(2, url: Self.pdf, names: ["Invoice.pdf"], count: 1, age: 120),
    ]
    let model = ShelfModel(
      source: StaticShelfSource(items), now: { ShelfFixtures.now },
      calendar: ShelfFixtures.calendar)
    model.hostActions = [HostButtonSnapshotTests.chat, HostButtonSnapshotTests.note]
    model.opened()
    await model.settle()
    model.hover(1, inside: true)
    let resources = Self.resources(await Self.pictures())
    let card = try #require(model.entries.first { $0.id == 1 }?.card)
    let size = CGSize(
      width: resources.theme.cardSize.width + 16, height: resources.theme.cardSize.height + 16)
    let view = ShelfCardCell(model: model, card: card, resources: resources)
      .padding(8)
      .background(Color.black)
    assert(SnapshotRenderer.image(of: view, size: size), named: "files-stack-hover")
  }

  // MARK: expanded view

  @Test func theExpandedGridShowsFilePictures() async {
    let items =
      [
        Self.item(11, url: Self.photo, names: ["Hill.png", "a.txt", "b.txt"], count: 3, age: 30),
        Self.item(12, url: Self.pdf, names: ["Invoice.pdf"], count: 1, age: 40),
        Self.item(13, url: Self.folder, names: ["Projects"], count: 1, age: 50),
        Self.item(14, url: Self.gone, names: ["Moved.pdf"], count: 1, age: 70),
      ] + ShelfFixtures.items.prefix(2)
    let model = ShelfModel(
      source: StaticShelfSource(items), now: { ShelfFixtures.now },
      calendar: ShelfFixtures.calendar)
    model.hostActions = ShelfViewSnapshotTests.hostActions
    model.opened()
    await model.settle()
    model.use(.expand)
    let resources = Self.resources(await Self.pictures())
    let geometry = NotchGeometry.make(for: NotchViewSnapshotTests.notchScreen, style: .notch)
    let view = NotchView(geometry: geometry, phase: .open, size: model.size) {
      ShelfView(
        model: model, cameraWidth: geometry.outline(for: .closed).body.width,
        resources: resources)
    }
    .background(Color(white: 0.82))
    assertSnapshot(
      of: SnapshotRenderer.image(of: view, size: geometry.canvas(for: model.size).size),
      as: .image(precision: 1, perceptualPrecision: 0.98), named: "notch-grid-files",
      testName: "expanded")
  }

  // MARK: preview panel

  struct PreviewCase {
    let name: String
    let url: URL
    let names: [String]
    let count: Int
  }

  static let previewCases: [PreviewCase] = [
    PreviewCase(name: "file-photo", url: photo, names: ["Hill.png"], count: 1),
    PreviewCase(
      name: "files-pdf", url: pdf,
      names: ["Invoice.pdf", "Notes.txt", "Shelf sketch.png", "Budget 2027.numbers"], count: 1_204),
    PreviewCase(name: "folder", url: folder, names: ["Projects"], count: 1),
  ]

  @Test func previews() async {
    for test in Self.previewCases {
      await preview(test)
    }
  }

  private func preview(_ test: PreviewCase) async {
    let pictures = FilePictures(maker: SnapshotFilePictures(), sleep: neverFires)
    let outcome = await pictures.load(test.url, size: .preview, clipID: 1)
    let card = ShelfCard(
      Self.item(url: test.url, names: Array(test.names.prefix(3)), count: test.count),
      now: ShelfFixtures.now, slot: nil)
    let preview = ShelfPreview(
      card: card,
      detail: ClipPreviewDetail(
        fileNames: test.names, fileCount: test.count, folder: "/Users/ana/Documents"),
      failed: false, categories: ShelfPreviewSnapshotTests.categories, filePicture: outcome)
    let view = ShelfPreviewView(preview: preview, theme: ShelfTheme())
      .background(Color(white: 0.82))
    assertSnapshot(
      of: SnapshotRenderer.image(of: view, size: ShelfPreviewSnapshotTests.size),
      as: .image(precision: 1, perceptualPrecision: 0.98), named: test.name,
      testName: "preview")
  }
}

/// File pictures drawn in code, so the snapshots never depend on Quick
/// Look or on the test Mac's files and icons.
final class SnapshotFilePictures: FilePictureMaker {
  func lookup(_ url: URL) async -> FileLookup {
    switch url {
    case FilePictureSnapshotTests.photo, FilePictureSnapshotTests.pdf:
      .found(FileStamp(modified: ShelfFixtures.now, byteCount: 10_000, isFolder: false))
    case FilePictureSnapshotTests.folder:
      .found(FileStamp(modified: ShelfFixtures.now, byteCount: nil, isFolder: true))
    default:
      .missing
    }
  }

  func picture(of url: URL, maxPixelSize: Int, iconOnly: Bool) async -> FilePicture? {
    switch url {
    case FilePictureSnapshotTests.photo:
      FilePicture(
        image: NSBitmapImageRep(data: ShelfFixtures.picture)!.cgImage!, kind: .content)
    case FilePictureSnapshotTests.pdf:
      FilePicture(image: Self.page, kind: .content)
    case FilePictureSnapshotTests.folder:
      FilePicture(image: Self.folderIcon, kind: .icon)
    default:
      nil
    }
  }

  /// A portrait document page: a coloured heading and lines of grey text.
  static let page: CGImage = draw(width: 360, height: 480) { context in
    context.setFillColor(CGColor(gray: 1, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: 360, height: 480))
    context.setFillColor(CGColor(srgbRed: 0.2, green: 0.45, blue: 0.7, alpha: 1))
    context.fill(CGRect(x: 32, y: 400, width: 180, height: 28))
    context.setFillColor(CGColor(gray: 0.72, alpha: 1))
    for line in 0..<14 {
      let width = line % 4 == 3 ? 180 : 296
      context.fill(CGRect(x: 32, y: 360 - line * 22, width: width, height: 9))
    }
  }

  /// A folder shape in our own flat style (not Finder's icon).
  static let folderIcon: CGImage = draw(width: 128, height: 128) { context in
    context.setFillColor(CGColor(srgbRed: 0.33, green: 0.6, blue: 0.85, alpha: 1))
    context.addPath(
      CGPath(
        roundedRect: CGRect(x: 10, y: 80, width: 48, height: 22), cornerWidth: 6,
        cornerHeight: 6, transform: nil))
    context.fillPath()
    context.setFillColor(CGColor(srgbRed: 0.45, green: 0.72, blue: 0.95, alpha: 1))
    context.addPath(
      CGPath(
        roundedRect: CGRect(x: 8, y: 18, width: 112, height: 74), cornerWidth: 10,
        cornerHeight: 10, transform: nil))
    context.fillPath()
  }

  private static func draw(width: Int, height: Int, _ body: (CGContext) -> Void) -> CGImage {
    let context = CGContext(
      data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
      space: CGColorSpace(name: CGColorSpace.sRGB)!,
      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    body(context)
    return context.makeImage()!
  }
}
