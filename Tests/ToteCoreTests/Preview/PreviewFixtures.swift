import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

@testable import ToteCore

/// Pictures made in code for the preview tests. Never read from the screen.
enum PreviewFixtures {
  /// A PNG of one flat colour. Flat, so even a 6000 x 4000 picture encodes
  /// to a small file in a few milliseconds.
  static func png(width: Int, height: Int) -> Data {
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    let context = CGContext(
      data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.setFillColor(CGColor(srgbRed: 0.88, green: 0.48, blue: 0.37, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    let data = NSMutableData()
    let destination = CGImageDestinationCreateWithData(
      data as CFMutableData, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(destination, context.makeImage()!, nil)
    CGImageDestinationFinalize(destination)
    return data as Data
  }
}
