import AppKit
import SwiftUI

@testable import ToteCore
@testable import ToteUI

/// Draws a SwiftUI view into a 2x bitmap through `NSHostingView` and
/// `cacheDisplay`, with no window: nothing appears on the screen.
///
/// Not `ImageRenderer`: it cannot draw AppKit-backed views (the search
/// field, scroll views) and paints a yellow "not supported" box instead.
/// The bitmap is made here at a fixed 2x scale, so the image does not
/// depend on the scale of the test Mac's screen.
@MainActor enum SnapshotRenderer {
  static func image(of view: some View, size: CGSize) -> NSImage {
    let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height))
    host.appearance = NSAppearance(named: .darkAqua)
    host.frame = CGRect(origin: .zero, size: size)
    host.layoutSubtreeIfNeeded()
    let rep = NSBitmapImageRep(
      bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2),
      bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
      colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = size
    host.cacheDisplay(in: host.bounds, to: rep)
    let image = NSImage(size: size)
    image.addRepresentation(rep)
    return image
  }
}

/// App icons for snapshots: a flat coloured square per known app, so the
/// images do not depend on which apps the test Mac has.
@MainActor final class FakeAppIcons: ShelfAppIcons {
  static let colors: [String: NSColor] = [
    "com.example.notes": .systemYellow,
    "com.example.browser": .systemBlue,
    "com.example.design": .systemPurple,
    "com.apple.finder": .systemTeal,
  ]

  func icon(forBundleID bundleID: String) -> NSImage? {
    guard let color = Self.colors[bundleID] else { return nil }
    return NSImage(size: CGSize(width: 32, height: 32), flipped: false) { rect in
      color.setFill()
      NSBezierPath(roundedRect: rect, xRadius: 7, yRadius: 7).fill()
      return true
    }
  }
}

/// Decodes inline image bytes; never reads a file.
@MainActor final class FakeThumbnails: ShelfThumbnails {
  func thumbnail(for image: ShelfImage) -> NSImage? {
    if case .data(let data) = image { return NSImage(data: data) }
    return nil
  }
}

enum ShelfFixtures {
  /// 2027-01-15 12:00 UTC.
  static let now = Date(timeIntervalSince1970: 1_800_014_400)

  static var calendar: Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    return calendar
  }

  @MainActor static var resources: ShelfResources {
    ShelfResources(icons: FakeAppIcons(), thumbnails: FakeThumbnails())
  }

  /// A landscape picture made in code: a sky gradient over a dark hill.
  static let picture: Data = {
    let width = 480
    let height = 320
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    let context = CGContext(
      data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let sky = CGGradient(
      colorsSpace: space,
      colors: [
        CGColor(srgbRed: 0.98, green: 0.62, blue: 0.35, alpha: 1),
        CGColor(srgbRed: 0.33, green: 0.38, blue: 0.78, alpha: 1),
      ] as CFArray, locations: [0, 1])!
    context.drawLinearGradient(
      sky, start: .zero, end: CGPoint(x: 0, y: height), options: [])
    context.setFillColor(CGColor(srgbRed: 0.12, green: 0.2, blue: 0.16, alpha: 1))
    context.fillEllipse(in: CGRect(x: -80, y: -220, width: 640, height: 360))
    let rep = NSBitmapImageRep(cgImage: context.makeImage()!)
    return rep.representation(using: .png, properties: [:])!
  }()

  static func clip(
    _ id: Clip.ID, _ kind: ClipKind, _ text: String?, age: TimeInterval,
    app: String? = "com.example.notes", favourite: Bool = false
  ) -> Clip {
    Clip(
      id: id, contentHash: "h\(id)", kind: kind, text: text, ocrText: nil, sourceApp: app,
      sourceAppName: app.map { _ in "Notes" }, copiedAt: now.addingTimeInterval(-age),
      isPinned: false, isFavourite: favourite, isScreenshot: false)
  }

  /// One of each card type, newest first, across three day sections.
  static let items: [ShelfItem] = [
    ShelfItem(clip: clip(1, .color, "#E07A5F", age: 60, app: "com.example.design")),
    ShelfItem(
      clip: clip(
        2, .text, "Ship the shelf on Friday.\nThen the preview panel, then drag-out.",
        age: 240)),
    ShelfItem(
      clip: clip(
        3, .link, "https://www.example.com/docs/getting-started", age: 900,
        app: "com.example.browser")),
    ShelfItem(
      clip: clip(4, .image, nil, age: 3_000, app: "com.apple.screencaptureui"),
      image: .data(picture)),
    ShelfItem(
      clip: clip(
        5, .code, "func greet(_ name: String) -> String {\n  \"Hello, \\(name)\"\n}",
        age: 86_400)),
    ShelfItem(
      clip: clip(6, .file, nil, age: 90_000, app: "com.apple.finder"),
      fileNames: ["Quarterly report.pdf", "Notes.txt"], fileCount: 2),
    ShelfItem(
      clip: clip(7, .json, "{\n  \"name\": \"Tote\",\n  \"version\": 1\n}", age: 4 * 86_400)),
    ShelfItem(clip: clip(8, .color, "#3D405B", age: 5 * 86_400, favourite: true)),
  ]
}

/// A fixed list of clips for the shelf snapshots. Filters only by terms and
/// kinds, which is all the snapshots use.
final class StaticShelfSource: ShelfSource {
  let items: [ShelfItem]
  let categoryList: [ClipCategory]
  let fails: Bool

  init(_ items: [ShelfItem], categories: [ClipCategory] = [], fails: Bool = false) {
    self.items = items
    self.categoryList = categories
    self.fails = fails
  }

  struct Failure: Error {}

  func page(_ query: SearchQuery, limit: Int, after cursor: SearchCursor?) async throws
    -> ShelfPage
  {
    if fails { throw Failure() }
    let hits = items.filter { item in
      (query.kinds.isEmpty || query.kinds.contains(item.clip.kind))
        && query.terms.allSatisfy { (item.clip.text ?? "").localizedCaseInsensitiveContains($0) }
    }
    return ShelfPage(items: Array(hits.prefix(limit)), next: nil)
  }

  // One page, never a next one, so a refresh never checks ids (R14d).
  func ids(_ query: SearchQuery, after cursor: SearchCursor, through end: SearchCursor?)
    async throws -> [Clip.ID]
  { [] }

  func items(_ ids: [Clip.ID]) async throws -> [ShelfItem] {
    items.filter { ids.contains($0.clip.id) }
  }

  func newest(limit: Int) async throws -> [Clip.ID] {
    if fails { throw Failure() }
    return items.prefix(limit).map(\.clip.id)
  }

  func categories() async throws -> [ClipCategory] { categoryList }

  func setFavourite(_ favourite: Bool, clipID: Clip.ID) async throws {}
  func setPinned(_ pinned: Bool, clipID: Clip.ID) async throws {}
  func createCategory(name: String, color: CategoryColor?) async throws -> ClipCategory {
    ClipCategory(id: 999, name: name, position: 999, color: color)
  }
  func renameCategory(id: ClipCategory.ID, to name: String) async throws {}
  func setCategoryColor(id: ClipCategory.ID, _ color: CategoryColor?) async throws {}
  func deleteCategory(id: ClipCategory.ID) async throws {}
  func setMember(_ member: Bool, clipID: Clip.ID, categoryID: ClipCategory.ID) async throws {}
}
