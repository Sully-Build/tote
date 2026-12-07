import Foundation
import Testing

@testable import ToteCore

/// The picture in the preview panel: its real size for the details, and a
/// copy decoded no larger than the panel needs (ENV-1 worst-case rule: a
/// 5K screenshot must not be decoded whole on every preview).
@Suite struct PreviewPictureReaderTests {
  @Test func aSmallPictureKeepsItsSizeAndIsDecodedWhole() {
    let png = PreviewFixtures.png(width: 480, height: 320)
    let picture = PreviewPictureReader.read(.data(png), byteCount: png.count)
    #expect(picture.pixelWidth == 480)
    #expect(picture.pixelHeight == 320)
    #expect(picture.byteCount == png.count)
    #expect(picture.image?.width == 480)
    #expect(picture.image?.height == 320)
  }

  @Test func aHugePictureFileIsDecodedNoLargerThanTheLimitAndInTime() throws {
    let folder = try StoreFixtures.temporaryFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let url = folder.appendingPathComponent("big.png")
    let png = PreviewFixtures.png(width: 6_000, height: 4_000)
    try png.write(to: url)

    // Measured about 50 ms. The time is a guard against a hang only: a
    // flat picture decodes whole about as fast. The bound that matters is
    // memory, the decoded size checked below (1600 px, not 6000).
    let picture = expectWithinBudget(.milliseconds(400)) {
      PreviewPictureReader.read(.file(url), byteCount: png.count)
    }
    #expect(picture.pixelWidth == 6_000)
    #expect(picture.pixelHeight == 4_000)
    #expect(picture.image?.width == PreviewLimits.pictureMaxPixelSize)
    #expect(picture.image.map { $0.height <= PreviewLimits.pictureMaxPixelSize } == true)
  }

  @Test func bytesThatAreNotAPictureGiveNoImageButKeepTheByteCount() {
    let picture = PreviewPictureReader.read(.data(Data("not a picture".utf8)), byteCount: 13)
    #expect(picture.image == nil)
    #expect(picture.pixelWidth == nil)
    #expect(picture.byteCount == 13)
  }

  @Test func aMissingFileGivesNoImage() {
    let url = URL(fileURLWithPath: "/nonexistent/tote/preview.png")
    let picture = PreviewPictureReader.read(.file(url), byteCount: 99)
    #expect(picture.image == nil)
    #expect(picture.byteCount == 99)
  }
}
