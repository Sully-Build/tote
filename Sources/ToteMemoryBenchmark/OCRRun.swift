import CoreGraphics
import CoreText
import Foundation
import ImageIO
import ToteBenchmarkSupport
import ToteCore
import UniformTypeIdentifiers

/// R14b/R14c: the memory of OCR alone. The seeded screenshots of
/// `measure` hold shapes, not text, so Vision does little work on them;
/// real screenshots are full of text. This stores 20 screenshots of 40
/// lines each (26 px, 13 pt at 2x) as image clips in a new store and drains
/// them with the helper's `OCRWorker.live` (its pacing, R14c) in a utility
/// task, as `BackgroundOCR` does. `gap` replaces the pacing's gap (`.zero`:
/// reads back to back, as before R14c). Prints the footprint after the
/// reads, its peak, the time taken and the characters read; never the text.
enum OCRRun {
  static let count = 20

  static func run(_ folder: BenchFolder, gap: Duration?) async throws {
    try folder.prepareForSeed()
    let store = try ClipStore(dataDir: folder.data)
    var ids: [Clip.ID] = []
    for index in 0..<count {
      ids.append(try store.insert(Seeder.screenshot(try textScreenshot(index))).clip.id)
    }
    let worker =
      gap.map {
        OCRWorker(
          store: store, recognizer: VisionTextRecognizer(), relief: MallocMemoryRelief(),
          pacing: OCRPacing(gap: $0))
      } ?? OCRWorker.live(store: store, hold: nil)
    let start = MemoryReading.now()
    let clock = ContinuousClock()
    let began = clock.now
    let read = await Task.detached(priority: .utility) { await worker.drain() }.value
    let took = clock.now - began
    try? await Task.sleep(for: .seconds(2))
    let end = MemoryReading.now()
    let characters = try ids.reduce(0) { $0 + (try store.clip(id: $1)?.ocrText?.count ?? 0) }
    print(
      [
        "RESULT", "ocr", "\(read) text screenshots read, gap \(worker.pacing.gap)",
        "footprintStart=\(start.footprint)", "footprint=\(end.footprint)",
        "peak=\(MemoryReading.peakFootprint())", "malloc=\(end.mallocInUse)",
        "purgeable=\(end.purgeableInUse)", "characters=\(characters)",
        "seconds=\(took.components.seconds)",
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
