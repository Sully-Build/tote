import CoreGraphics
import Foundation
import ImageIO

/// Reads an image clip's picture for the preview panel with ImageIO.
///
/// The size comes from the file header, without decoding. The picture is
/// decoded through ImageIO's thumbnail reader, which scales while it
/// decodes, so a 6000 x 4000 screenshot never becomes a 96 MB bitmap. Call
/// it off the main actor: even bounded, a decode takes milliseconds.
public enum PreviewPictureReader {
  public static func read(
    _ source: ShelfImage, byteCount: Int,
    maxPixelSize: Int = PreviewLimits.pictureMaxPixelSize
  ) -> PreviewPicture {
    let imageSource: CGImageSource? =
      switch source {
      case .file(let url): CGImageSourceCreateWithURL(url as CFURL, nil)
      case .data(let data): CGImageSourceCreateWithData(data as CFData, nil)
      }
    guard let imageSource, CGImageSourceGetCount(imageSource) > 0 else {
      return PreviewPicture(image: nil, pixelWidth: nil, pixelHeight: nil, byteCount: byteCount)
    }
    let properties =
      CGImageSourceCopyPropertiesAtIndex(imageSource, 0, nil) as? [CFString: Any] ?? [:]
    var width = properties[kCGImagePropertyPixelWidth] as? Int
    var height = properties[kCGImagePropertyPixelHeight] as? Int
    // Orientations 5 to 8 turn the picture a quarter: width and height swap.
    if let orientation = properties[kCGImagePropertyOrientation] as? Int, orientation >= 5 {
      swap(&width, &height)
    }
    let options: [CFString: Any] = [
      kCGImageSourceCreateThumbnailFromImageAlways: true,
      kCGImageSourceCreateThumbnailWithTransform: true,
      kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
      kCGImageSourceShouldCacheImmediately: true,
    ]
    let image = CGImageSourceCreateThumbnailAtIndex(imageSource, 0, options as CFDictionary)
    return PreviewPicture(
      image: image, pixelWidth: width, pixelHeight: height, byteCount: byteCount)
  }
}
