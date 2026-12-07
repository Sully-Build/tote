import AppKit
import ImageIO
import SwiftUI
import ToteCore

/// The shelf's look. Our own style (DESIGN.md decision 25): a pure black
/// panel plus an accent colour. Fixed values, not `Color.accentColor`: the
/// system accent changes with the user's setting, so snapshots would change
/// from Mac to Mac. S16 passes the host's accent, font and radius here.
public struct ShelfTheme: Sendable {
  public var accent: Color
  public var cardRadius: CGFloat
  public var cardSize: CGSize

  public init(
    accent: Color = Color(.sRGB, red: 0.26, green: 0.56, blue: 1, opacity: 1),
    cardRadius: CGFloat = 16,
    cardSize: CGSize = CGSize(width: 240, height: 172)
  ) {
    self.accent = accent
    self.cardRadius = cardRadius
    self.cardSize = cardSize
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

/// What the shelf views need from outside: the look, the two readers, and
/// drag-out.
public struct ShelfResources {
  public var theme: ShelfTheme
  public var icons: any ShelfAppIcons
  public var thumbnails: any ShelfThumbnails
  /// Drags cards into other apps (S13). `nil`: cards do not drag.
  public var drag: ShelfDrag?

  public init(
    theme: ShelfTheme = ShelfTheme(), icons: any ShelfAppIcons,
    thumbnails: any ShelfThumbnails, drag: ShelfDrag? = nil
  ) {
    self.theme = theme
    self.icons = icons
    self.thumbnails = thumbnails
    self.drag = drag
  }

  /// The real readers, and drag-out when a drag source is given.
  @MainActor public static func live(
    theme: ShelfTheme = ShelfTheme(), dragSource: (any DragSource)? = nil
  ) -> ShelfResources {
    ShelfResources(
      theme: theme, icons: WorkspaceAppIcons(), thumbnails: ImageIOThumbnails(),
      drag: dragSource.map { ShelfDrag(source: $0) })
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
  /// Keyed by `NSURL` or by `NSData`, whose equality compares every byte,
  /// so two small inline images never share a picture.
  private let cache = NSCache<NSObject, NSImage>()

  public init() {
    cache.countLimit = 200
  }

  public func thumbnail(for image: ShelfImage) -> NSImage? {
    let key: NSObject
    let source: CGImageSource?
    switch image {
    case .file(let url):
      key = url as NSURL
      if let cached = cache.object(forKey: key) { return cached }
      source = CGImageSourceCreateWithURL(url as CFURL, nil)
    case .data(let data):
      key = data as NSData
      if let cached = cache.object(forKey: key) { return cached }
      source = CGImageSourceCreateWithData(data as CFData, nil)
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
    cache.setObject(thumbnail, forKey: key)
    return thumbnail
  }
}
