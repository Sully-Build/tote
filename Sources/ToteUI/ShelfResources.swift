import AppKit
import ImageIO
import SwiftUI
import ToteCore

/// The shelf's look. Our own style (DESIGN.md decision 25): a pure black
/// panel plus the host's accent colour, font and corner radius. Fixed
/// values, not `Color.accentColor`: the system accent changes with the
/// user's setting, so snapshots would change from Mac to Mac. The host's
/// values arrive as `ShelfModel.theme` (`HostTheme`, S16); `ShelfView`
/// draws with `ShelfTheme(host:cardSize:)` built from it.
public struct ShelfTheme: Sendable {
  public var accent: Color
  public var cardRadius: CGFloat
  public var cardSize: CGSize
  /// An installed font family, or `nil` for the system font.
  public var fontFamily: String?
  /// Text on the accent (`HostTheme.onAccent`).
  public var onAccent: Color
  /// The selection outline and notice icon on the black panel
  /// (`HostTheme.outline`).
  public var outline: Color

  public init(
    accent: Color = Color(.sRGB, red: 0.26, green: 0.56, blue: 1, opacity: 1),
    cardRadius: CGFloat = 16,
    cardSize: CGSize = CGSize(width: 240, height: 172),
    fontFamily: String? = nil,
    onAccent: Color = .white,
    outline: Color? = nil
  ) {
    self.accent = accent
    self.cardRadius = cardRadius
    self.cardSize = cardSize
    self.fontFamily = fontFamily
    self.onAccent = onAccent
    self.outline = outline ?? accent
  }

  /// The host's theme. A family that is not installed on this Mac becomes
  /// the system font here, so every text has one known fallback instead of
  /// whatever SwiftUI picks for a missing name.
  @MainActor public init(host: HostTheme, cardSize: CGSize = CGSize(width: 240, height: 172)) {
    self.init(
      accent: Color(host.accent), cardRadius: CGFloat(host.cornerRadius), cardSize: cardSize,
      fontFamily: host.fontFamily.flatMap { Self.isUsable($0) ? $0 : nil },
      onAccent: Color(host.onAccent), outline: Color(host.outline))
  }

  /// Whether a font family can draw the shelf's text, asked once per
  /// family: the views build a theme on every redraw, for every card.
  @MainActor private static var usable: [String: Bool] = [:]

  /// Installed, and its regular face has Latin letters and digits. A
  /// symbol font (Zapf Dingbats, Webdings) is installed but would turn
  /// every label into pictures.
  @MainActor static func isUsable(_ family: String) -> Bool {
    if let known = usable[family] { return known }
    var found = false
    if NSFontManager.shared.availableMembers(ofFontFamily: family) != nil,
      let font = NSFontManager.shared.font(withFamily: family, traits: [], weight: 5, size: 12)
    {
      let sample = Array("Aa1".utf16)
      var glyphs = [CGGlyph](repeating: 0, count: sample.count)
      found = CTFontGetGlyphsForCharacters(font as CTFont, sample, &glyphs, sample.count)
    }
    usable[family] = found
    return found
  }

  /// Text in the host's font. Code keeps the system monospaced font (its
  /// columns must line up); symbols are not text and keep theirs.
  public func font(size: CGFloat, weight: Font.Weight = .regular) -> Font {
    guard let fontFamily else { return .system(size: size, weight: weight) }
    return .custom(fontFamily, size: size).weight(weight)
  }

  /// The same font for AppKit views (the search field).
  @MainActor public func nsFont(size: CGFloat) -> NSFont {
    fontFamily.flatMap {
      NSFontManager.shared.font(withFamily: $0, traits: [], weight: 5, size: size)
    } ?? .systemFont(ofSize: size)
  }
}

/// The icon of the app a clip came from (AGENTS.md rule 2: `NSWorkspace`
/// goes behind a protocol, so snapshots do not depend on the apps
/// installed on the test Mac).
@MainActor public protocol ShelfAppIcons {
  func icon(forBundleID bundleID: String) -> NSImage?
}

/// The picture on an image card. Reads files, so it sits behind a
/// protocol; tests pass a fake.
@MainActor public protocol ShelfThumbnails {
  func thumbnail(for image: ShelfImage) -> NSImage?
}

/// What the shelf views need from outside: the look, the readers, and
/// drag-out.
public struct ShelfResources {
  public var theme: ShelfTheme
  public var icons: any ShelfAppIcons
  public var thumbnails: any ShelfThumbnails
  /// Pictures of files for file cards (item R8). `nil`: file cards show
  /// the plain icon.
  public var filePictures: FilePictures?
  /// Drags cards into other apps (S13). `nil`: cards do not drag.
  public var drag: ShelfDrag?
  /// Trims the card pictures when the notch closes (R14b). `nil`: they
  /// stay until the cache lets them go.
  public var pictureMemory: ShelfPictureMemory?

  public init(
    theme: ShelfTheme = ShelfTheme(), icons: any ShelfAppIcons,
    thumbnails: any ShelfThumbnails, filePictures: FilePictures? = nil, drag: ShelfDrag? = nil,
    pictureMemory: ShelfPictureMemory? = nil
  ) {
    self.theme = theme
    self.icons = icons
    self.thumbnails = thumbnails
    self.filePictures = filePictures
    self.drag = drag
    self.pictureMemory = pictureMemory
  }

  /// The real readers, and drag-out when a drag source is given. Image
  /// card and file card pictures share one cache, so together they stay
  /// inside the S18 budget, and it is trimmed when the notch closes
  /// (R14b).
  @MainActor public static func live(
    theme: ShelfTheme = ShelfTheme(), dragSource: (any DragSource)? = nil
  ) -> ShelfResources {
    let cache = PictureCache()
    let filePictures = FilePictures(maker: QuickLookFilePictures(), cache: cache)
    return ShelfResources(
      theme: theme, icons: WorkspaceAppIcons(), thumbnails: ImageIOThumbnails(cache: cache),
      filePictures: filePictures, drag: dragSource.map { ShelfDrag(source: $0) },
      pictureMemory: ShelfPictureMemory(cache: cache, filePictures: filePictures))
  }
}

/// App icons from `NSWorkspace`, cached by bundle id (a missing app too,
/// so it is not looked up again on every redraw).
@MainActor public final class WorkspaceAppIcons: ShelfAppIcons {
  private var cache: [String: NSImage?] = [:]

  public init() {}

  public func icon(forBundleID bundleID: String) -> NSImage? {
    if let cached = cache[bundleID] { return cached }
    let icon = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID).map {
      NSWorkspace.shared.icon(forFile: $0.path)
    }
    cache[bundleID] = icon
    return icon
  }
}

/// Card pictures made with ImageIO's thumbnail reader, cached.
///
/// A screenshot can be 5K pixels wide; decoding it whole for a 240 pt card
/// would cost tens of megabytes and a visible pause per card. ImageIO reads
/// a small version (`maxPixelSize`) instead, and the cache keeps it while
/// the shelf scrolls back and forth.
@MainActor public final class ImageIOThumbnails: ShelfThumbnails {
  /// Twice the card width, for Retina screens.
  public static let maxPixelSize = 520
  /// Bitmap bytes the cache keeps (S18), shared with the file cards'
  /// pictures (item R8): `PictureCache.byteLimit`.
  public static let cacheByteLimit = PictureCache.byteLimit
  /// Keyed by `NSURL` or by `NSData`, whose equality compares every byte,
  /// so two small inline images never share a picture. File pictures use
  /// string keys, so the two never meet.
  /// Readable so a test can check the live shelf shares it with the file
  /// cards (item R8).
  let cache: PictureCache

  public init(cache: PictureCache = PictureCache()) {
    self.cache = cache
  }

  var cacheByteLimitInForce: Int { cache.byteLimitInForce }

  /// What one picture costs the cache: its decoded bytes.
  static func cost(of image: CGImage) -> Int {
    image.bytesPerRow * image.height
  }

  public func thumbnail(for image: ShelfImage) -> NSImage? {
    let key = PictureCache.key(for: image)
    if let cached = cache.object(forKey: key) as? NSImage { return cached }
    let source: CGImageSource? =
      switch image {
      case .file(let url): CGImageSourceCreateWithURL(url as CFURL, nil)
      case .data(let data): CGImageSourceCreateWithData(data as CFData, nil)
      }
    let options: [CFString: Any] = [
      kCGImageSourceCreateThumbnailFromImageAlways: true,
      kCGImageSourceCreateThumbnailWithTransform: true,
      kCGImageSourceThumbnailMaxPixelSize: Self.maxPixelSize,
    ]
    guard let source,
      let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    else { return nil }
    let thumbnail = NSImage(
      cgImage: cgImage, size: CGSize(width: cgImage.width, height: cgImage.height))
    cache.setObject(thumbnail, forKey: key, cost: Self.cost(of: cgImage))
    return thumbnail
  }
}
