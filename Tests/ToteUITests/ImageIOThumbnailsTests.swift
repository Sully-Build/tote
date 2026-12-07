import AppKit
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers

@testable import ToteCore
@testable import ToteUI

/// S18: the card picture cache is bounded by bytes, not only by count. 200
/// cached screenshot thumbnails of 520 px are about 135 MB of bitmaps, most
/// of the helper's memory, kept while the shelf is closed.
@MainActor @Suite struct ImageIOThumbnailsTests {
  /// A 2,000 x 1,000 PNG, as a screenshot would be.
  private static func png(width: Int, height: Int) throws -> Data {
    let context = try #require(
      CGContext(
        data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    context.setFillColor(CGColor(red: 0.2, green: 0.4, blue: 0.8, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    let image = try #require(context.makeImage())
    let data = NSMutableData()
    let destination = try #require(
      CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil))
    CGImageDestinationAddImage(destination, image, nil)
    #expect(CGImageDestinationFinalize(destination))
    return data as Data
  }

  @Test func aThumbnailIsSmallAndCostsItsBitmapBytes() throws {
    let thumbnails = ImageIOThumbnails()
    let picture = try #require(
      thumbnails.thumbnail(for: .data(try Self.png(width: 2_000, height: 1_000))))
    let cgImage = try #require(picture.cgImage(forProposedRect: nil, context: nil, hints: nil))

    #expect(max(cgImage.width, cgImage.height) <= ImageIOThumbnails.maxPixelSize)
    #expect(ImageIOThumbnails.cost(of: cgImage) == cgImage.bytesPerRow * cgImage.height)
  }

  /// About 70 screenshot thumbnails: more than the expanded grid shows at
  /// once, a third of what the count limit alone allowed.
  @Test func theCacheHoldsAtMost48Megabytes() {
    #expect(ImageIOThumbnails.cacheByteLimit == 48 * 1_024 * 1_024)
    #expect(ImageIOThumbnails().cacheByteLimitInForce == ImageIOThumbnails.cacheByteLimit)
  }
}
