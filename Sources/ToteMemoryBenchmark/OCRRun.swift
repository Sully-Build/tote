import CoreGraphics
import CoreText
import Foundation
import ImageIO
import ToteBenchmarkSupport
import ToteCore
import UniformTypeIdentifiers

/// R14b: the memory of OCR alone. The seeded screenshots of `measure` hold
/// shapes, not text, so Vision does little work on them; real screenshots
/// are full of text. This reads 20 screenshots of 40 lines each (26 px,
/// 13 pt at 2x) one after another through the real `VisionTextRecognizer`
/// in a utility task, as `BackgroundOCR` does, and prints the footprint
/// after the reads and its peak. Counts only, never the text.
enum OCRRun {
  static let count = 20

  static func run(_ folder: BenchFolder) async throws {
    try folder.prepareForSeed()
    let urls = try (0..<count).map { index in
      let url = folder.files.appendingPathComponent("text-shot-\(index).png")
      try textScreenshot(index).write(to: url)
      return url
    }
    let start = MemoryReading.now()
    let read = await Task.detached(priority: .utility) { () -> Int in
      var characters = 0
      for url in urls {
        let text = (try? await VisionTextRecognizer().recognizeText(in: .file(url))) ?? ""
        characters += text.count
      }
      return characters
    }.value
    try? await Task.sleep(for: .seconds(2))
    let end = MemoryReading.now()
    print(
      [
        "RESULT", "ocr", "\(count) text screenshots read",
        "footprintStart=\(start.footprint)", "footprint=\(end.footprint)",
        "peak=\(MemoryReading.peakFootprint())", "malloc=\(end.mallocInUse)",
        "purgeable=\(end.purgeableInUse)", "characters=\(read)",
      ].joined(separator: "|"))
  }

  static func textScreenshot(_ index: Int) throws -> Data {
    let context = CGContext(
      data: nil, width: 2_880, height: 1_800, bitsPerComponent: 8, bytesPerRow: 0,
      space: CGColorSpace(name: CGColorSpace.sRGB)!,
      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.setFillColor(CGColor(gray: 1, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: 2_880, height: 1_800))
    let font = CTFontCreateWithName("Helvetica" as CFString, 26, nil)
    for line in 0..<40 {
      let words = Seeder.shortText(index * 40 + line)
      let text = NSAttributedString(
        string: "Line \(line): \(words)",
        attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font])
      context.textPosition = CGPoint(x: 100 + (line % 2) * 1_400, y: 1_700 - (line / 2) * 80)
      CTLineDraw(CTLineCreateWithAttributedString(text), context)
    }
    let data = NSMutableData()
    let destination = CGImageDestinationCreateWithData(
      data, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(destination, context.makeImage()!, nil)
    CGImageDestinationFinalize(destination)
    return data as Data
  }
}
