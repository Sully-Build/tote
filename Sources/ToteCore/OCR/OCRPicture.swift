import CoreGraphics
import Foundation
import ImageIO

/// The picture Vision reads for OCR (R14b).
///
/// Vision given the image file decodes it at full size and works on all of
/// it: 20 reads of 2,880 x 1,800 screenshots left 28 to 46 MB of freed
/// memory in the helper (R14 benchmark). A picture of at most
/// `maxPixelSize` on its long side keeps text at normal screen sizes
/// readable (13 pt at 2x is 26 px; at 2,000 / 2,880 it is about 18 px) and
/// costs Vision about half the pixels.
public enum OCRPicture {
  /// Longest side in pixels.
  public static let maxPixelSize = 2_000

  /// The picture, upright, never larger than the image. Throws
  /// `TextRecognitionError.unreadableImage` for bytes or a file ImageIO
  /// cannot decode, and for a missing file.
  public static func make(_ image: OCRImage) throws -> CGImage {
    let source: CGImageSource? =
      switch image {
      case .data(let data): CGImageSourceCreateWithData(data as CFData, nil)
      case .file(let url): CGImageSourceCreateWithURL(url as CFURL, nil)
      }
    guard let source, CGImageSourceGetCount(source) > 0,
      let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
      let width = properties[kCGImagePropertyPixelWidth] as? Int,
      let height = properties[kCGImagePropertyPixelHeight] as? Int
    else { throw TextRecognitionError.unreadableImage }
    let options: [CFString: Any] = [
      kCGImageSourceCreateThumbnailFromImageAlways: true,
      kCGImageSourceCreateThumbnailWithTransform: true,
      kCGImageSourceShouldCacheImmediately: true,
      // Never larger than the image: ImageIO would scale a small one up.
      kCGImageSourceThumbnailMaxPixelSize: min(max(width, height), maxPixelSize),
    ]
    guard let picture = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    else { throw TextRecognitionError.unreadableImage }
    return picture
  }
}
