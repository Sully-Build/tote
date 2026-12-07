import CoreGraphics
import CoreText
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
import os

@testable import ToteCore

/// R14b: Vision reads a picture of at most 2,000 px on its long side, not
/// the full image. 20 reads of 2,880 x 1,800 screenshots left 28 to 46 MB
/// of freed memory in the helper (R14 benchmark). Checked by pixel counts.
@Suite(.serialized, .timeLimit(.minutes(3))) struct OCRPictureTests {
  @Test func theCapIs2000Pixels() {
    #expect(OCRPicture.maxPixelSize == 2_000)
  }

  /// (width, height) -> the long side Vision gets. Never larger than the
  /// cap, never made larger than the image.
  @Test(arguments: [
    (2_880, 1_800, 2_000),  // 15" Retina screenshot
    (5_120, 2_880, 2_000),  // 5K screenshot
    (1_800, 4_000, 2_000),  // tall: the long side is the height
    (2_000, 2_000, 2_000),  // exactly the cap
    (1_000, 800, 1_000),  // small: unchanged
    (64, 32, 64),
  ])
  func aPictureForOCRIsAtMostTheCap(width: Int, height: Int, longSide: Int) throws {
    let png = try Self.png(width: width, height: height)
    for image in [OCRImage.data(png)] {
      let picture = try OCRPicture.make(image)
      #expect(max(picture.width, picture.height) == longSide)
      #expect(picture.width * picture.height <= OCRPicture.maxPixelSize * OCRPicture.maxPixelSize)
      // The shape stays: within a pixel of the original ratio.
      let expectedShort = Double(min(width, height)) * Double(longSide) / Double(max(width, height))
      #expect(abs(Double(min(picture.width, picture.height)) - expectedShort) <= 1)
    }
  }

  @Test func aFileIsShrunkTheSameWay() throws {
    try StoreFixtures.withTemporaryFolder { folder in
      let url = folder.appendingPathComponent("shot.png")
      try Self.png(width: 2_880, height: 1_800).write(to: url)
      let picture = try OCRPicture.make(.file(url))
      #expect(picture.width == 2_000 && picture.height == 1_250)
    }
  }

  @Test(arguments: [Data("not an image".utf8), Data()])
  func bytesThatAreNotAnImageAreUnreadable(_ data: Data) {
    #expect(throws: TextRecognitionError.unreadableImage) { try OCRPicture.make(.data(data)) }
  }

  @Test func aMissingFileIsUnreadable() throws {
    try StoreFixtures.withTemporaryFolder { folder in
      _ = #expect(throws: TextRecognitionError.unreadableImage) {
        try OCRPicture.make(.file(folder.appendingPathComponent("gone.png")))
      }
    }
  }

  /// The real Vision read of a 2,880 x 1,800 screenshot with text at the
  /// sizes macOS draws (13 pt and 11 pt at 2x: 26 and 22 px). Vision gets
  /// 2,000 x 1,250 pixels (text at about 18 and 15 px) and still reads it.
  @Test func visionGetsTheShrunkPictureAndStillReadsNormalText() async throws {
    let sizes = OSAllocatedUnfairLock(initialState: [(Int, Int)]())
    let recognizer = VisionTextRecognizer(
      gate: VisionGate(),
      onPicture: { picture in
        sizes.withLock { $0.append((picture.width, picture.height)) }
      })
    let png = try Self.screenshot(lines: [
      (26, "Invoice number 48213 is due on Friday"),
      (22, "Shipped to Lisbon by the morning train"),
    ])

    let text = try await readUnlessVisionIsUnavailable(recognizer, .data(png))

    let seen = sizes.withLock { $0 }
    #expect(!seen.isEmpty)
    #expect(seen.allSatisfy { $0.0 == 2_000 && $0.1 == 1_250 })
    guard let text else { return }
    #expect(text.contains("Invoice number 48213 is due on Friday"))
    #expect(text.contains("Shipped to Lisbon by the morning train"))
  }

  /// The picture (about 10 MB for a screenshot) is freed after the read:
  /// nothing in Tote keeps it. Vision may hold it for a moment while it
  /// tears down after `perform` returns (seen in about half the runs under
  /// load, R14c), so the check waits for the free with a hang limit (a
  /// count check, ENV-4), not for a time.
  @Test func thePictureIsFreedAfterTheRead() async throws {
    final class Watch: @unchecked Sendable {
      weak var picture: AnyObject?
      var heldDuringTheRead = false
    }
    let watch = Watch()
    let recognizer = VisionTextRecognizer(
      gate: VisionGate(),
      onPicture: { picture in
        watch.picture = picture
        watch.heldDuringTheRead = watch.picture != nil
      })
    let png = try Self.screenshot(lines: [(26, "Invoice number 48213 is due on Friday")])

    _ = try await readUnlessVisionIsUnavailable(recognizer, .data(png))

    // The watch works: it saw the picture while the read held it.
    #expect(watch.heldDuringTheRead)
    let deadline = ContinuousClock.now + .seconds(10)
    while watch.picture != nil && ContinuousClock.now < deadline {
      try await Task.sleep(for: .milliseconds(5))
    }
    #expect(watch.picture == nil)
  }

  // MARK: - Pictures

  static func png(width: Int, height: Int) throws -> Data {
    let context = try #require(Self.context(width: width, height: height))
    context.setFillColor(CGColor(red: 0.2, green: 0.4, blue: 0.8, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    return try Self.encode(try #require(context.makeImage()))
  }

  /// White, with black text lines at the given pixel heights, as in a
  /// window on a 2x screen.
  static func screenshot(lines: [(size: CGFloat, text: String)]) throws -> Data {
    let context = try #require(Self.context(width: 2_880, height: 1_800))
    context.setFillColor(CGColor(gray: 1, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: 2_880, height: 1_800))
    var y: CGFloat = 1_500
    for line in lines {
      let font = CTFontCreateWithName("Helvetica" as CFString, line.size, nil)
      let attributed = NSAttributedString(
        string: line.text,
        attributes: [
          NSAttributedString.Key(kCTFontAttributeName as String): font,
          NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(
            gray: 0, alpha: 1),
        ])
      context.textPosition = CGPoint(x: 300, y: y)
      CTLineDraw(CTLineCreateWithAttributedString(attributed), context)
      y -= line.size * 3
    }
    return try Self.encode(try #require(context.makeImage()))
  }

  static func context(width: Int, height: Int) -> CGContext? {
    CGContext(
      data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
      space: CGColorSpace(name: CGColorSpace.sRGB)!,
      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
  }

  static func encode(_ image: CGImage) throws -> Data {
    let data = NSMutableData()
    let destination = try #require(
      CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil))
    CGImageDestinationAddImage(destination, image, nil)
    #expect(CGImageDestinationFinalize(destination))
    return data as Data
  }
}
