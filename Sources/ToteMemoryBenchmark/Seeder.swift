import CoreGraphics
import Foundation
import ImageIO
import ToteCore
import UniformTypeIdentifiers
import os

/// The benchmark's folder: `data/` is the helper's data folder (the
/// store), `files/` holds real files that file clips point to, so Quick
/// Look can make their pictures (item R8).
struct BenchFolder {
  let root: URL
  var data: URL { root.appendingPathComponent("data", isDirectory: true) }
  var files: URL { root.appendingPathComponent("files", isDirectory: true) }
  /// Written by `seed`. `clean` removes only a folder that holds it, so a
  /// wrong path in the script can never delete anything else.
  var marker: URL { root.appendingPathComponent(".tote-memory-benchmark") }

  func remove() throws {
    guard FileManager.default.fileExists(atPath: marker.path) else {
      throw BenchError.notABenchFolder
    }
    try FileManager.default.removeItem(at: root)
  }
}

/// Fills a new store with a heavy, realistic history of 10,000 clips, in a
/// process of its own, so the measured process opens it as a helper opens
/// a history it did not write.
///
/// The mix (oldest to newest over 25 days, so a 90-day retention keeps it
/// all): 1,000 screenshots (2,880 x 1,800 PNGs of window-like shapes, each
/// a blob file, OCR already done with about 1,200 characters of text);
/// 500 file copies of 1 to 3 real files (half PNG, half text); 1,000 long
/// texts of 6 to 10 KB; 200 non-Latin texts of about 12 KB (AUDIT 6's
/// worst case: 3 bytes a character); three 800 KB texts; code, links,
/// colours and short texts for the rest. No content is ever printed.
enum Seeder {
  static let clipCount = 10_000
  static let screenshotSize = (width: 2_880, height: 1_800)
  static let variants = 8
  static let days = 25.0

  private final class Clock: Sendable {
    let now = OSAllocatedUnfairLock(initialState: Date())
  }

  static func run(_ folder: BenchFolder) throws {
    let fileManager = FileManager.default
    try fileManager.createDirectory(at: folder.files, withIntermediateDirectories: true)
    try Data().write(to: folder.marker)
    let clock = Clock()
    let start = Date().addingTimeInterval(-days * 86_400)
    clock.now.withLock { $0 = start }
    let store = try ClipStore(dataDir: folder.data, now: { clock.now.withLock { $0 } })
    let pictures = (0..<variants).map { screenshotPNG(variant: $0) }
    let step = days * 86_400 / Double(clipCount + 1)

    for index in 0..<clipCount {
      clock.now.withLock { $0 = start.addingTimeInterval(step * Double(index + 1)) }
      if index % 10 == 0 {
        let png = unique(pictures[(index / 10) % variants], index)
        let id = try store.insert(screenshot(png)).clip.id
        try store.recordOCR(.read(ocrText(index)), clipID: id)
      } else if index % 20 == 5 {
        let urls = try files(for: index, pictures: pictures, in: folder.files)
        _ = try store.insert(fileCopy(urls))
      } else if index % 4_000 == 1 {
        _ = try store.insert(
          text(String(repeating: "line \(index) of a huge log\n", count: 32_000)))
      } else if index % 10 == 3 {
        _ = try store.insert(text(longText(index, bytes: 6_000 + (index % 5) * 1_000)))
      } else if index % 50 == 7 {
        _ = try store.insert(text(nonLatinText(index)))
      } else if index % 10 == 2 {
        let code = (0..<20).map { "  let value\($0) = compute(\(index), \($0)) // step" }
        _ = try store.insert(
          clip("func f\(index)() {\n" + code.joined(separator: "\n") + "\n}", kind: .code))
      } else if index % 10 == 4 {
        _ = try store.insert(clip("https://example.com/docs/page/\(index)?ref=bench", kind: .link))
      } else if index % 20 == 6 {
        _ = try store.insert(
          clip(String(format: "#%06X", (index * 2_654_435_761) & 0xFF_FFFF), kind: .color))
      } else {
        _ = try store.insert(text(shortText(index)))
      }
    }
    // The one-time wipe of free pages (R6) runs at a history's first
    // launch. Done here, so each measured launch is an ordinary one and
    // not a VACUUM of the whole file (about 34 MB of SQLite page cache
    // while it runs).
    store.wipeFreedPagesIfNeeded()
  }

  // MARK: - Clips

  static func text(_ text: String) -> NewClip { clip(text, kind: .text) }

  static func clip(_ text: String, kind: ClipKind) -> NewClip {
    NewClip(
      items: [[.init(type: PasteboardType("public.utf8-plain-text"), data: Data(text.utf8))]],
      kind: kind, text: text, sourceApp: "com.example.editor", sourceAppName: "Editor")
  }

  static func screenshot(_ png: Data) -> NewClip {
    NewClip(
      items: [[.init(type: PasteboardType("public.png"), data: png)]], kind: .image, text: nil,
      sourceApp: "com.apple.screencaptureui", sourceAppName: "Screenshot", isScreenshot: true)
  }

  static func fileCopy(_ urls: [URL]) -> NewClip {
    NewClip(
      items: urls.map {
        [.init(type: PasteboardType("public.file-url"), data: Data($0.absoluteString.utf8))]
      }, kind: .file, text: nil, sourceApp: "com.apple.finder", sourceAppName: "Finder")
  }

  /// The PNG with bytes after its end, so every screenshot is a different
  /// blob (the store keeps one copy of equal content) and a different
  /// picture in the cache. ImageIO ignores bytes after the PNG's end.
  static func unique(_ png: Data, _ index: Int) -> Data {
    var data = png
    withUnsafeBytes(of: UInt64(index).littleEndian) { data.append(contentsOf: $0) }
    return data
  }

  /// One to three files; the first is new for each clip (its own picture),
  /// a PNG for even clips and a text file for odd ones.
  static func files(for index: Int, pictures: [Data], in folder: URL) throws -> [URL] {
    let first: URL
    if (index / 20) % 2 == 0 {
      first = folder.appendingPathComponent("shot-\(index).png")
      try unique(pictures[index % variants], index).write(to: first)
    } else {
      first = folder.appendingPathComponent("note-\(index).txt")
      try Data(longText(index, bytes: 2_000).utf8).write(to: first)
    }
    let more = (0..<(index % 3)).map { folder.appendingPathComponent("extra-\(index)-\($0).txt") }
    for url in more { try Data("extra \(index)".utf8).write(to: url) }
    return [first] + more
  }

  // MARK: - Text

  static let words = [
    "server", "invoice", "deploy", "error", "build", "meeting", "draft", "report", "stack",
    "query", "notes", "budget", "design", "ticket", "release", "customer", "schedule",
  ]

  static func shortText(_ index: Int) -> String {
    (0..<(6 + index % 14)).map { words[(index + $0 * 7) % words.count] }.joined(separator: " ")
      + " \(index)"
  }

  static func longText(_ index: Int, bytes: Int) -> String {
    var text = ""
    var word = index
    while text.utf8.count < bytes {
      text += words[word % words.count]
      text += word % 13 == 0 ? ".\n" : " "
      word += 7
    }
    return text + " \(index)"
  }

  /// About 4,000 CJK characters (3 UTF-8 bytes each): more than the 4,096
  /// scalars a card reads, so each card holds its full prefix.
  static func nonLatinText(_ index: Int) -> String {
    let scalars = (0..<4_200).map { offset in
      Character(UnicodeScalar(0x4E00 + UInt32((index * 31 + offset * 17) % 20_000))!)
    }
    return String(scalars) + " \(index)"
  }

  static func ocrText(_ index: Int) -> String {
    longText(index + 3, bytes: 1_200)
  }

  // MARK: - Pictures

  /// A screenshot-like picture: a desktop colour, window rectangles and
  /// rows of short bars like lines of text. Compresses like a real
  /// screenshot (a few hundred KB) and decodes to 2,880 x 1,800 pixels.
  static func screenshotPNG(variant: Int) -> Data {
    let (width, height) = screenshotSize
    let context = CGContext(
      data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
      space: CGColorSpace(name: CGColorSpace.sRGB)!,
      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    var random = UInt32(2_463_534_242 &+ UInt32(variant) &* 7_919)
    func next() -> Int {
      random ^= random << 13
      random ^= random >> 17
      random ^= random << 5
      return Int(random % 10_000)
    }
    context.setFillColor(
      CGColor(srgbRed: 0.1 + Double(variant) / 20, green: 0.3, blue: 0.5, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    for _ in 0..<6 {
      let window = CGRect(
        x: next() % (width - 1_200), y: next() % (height - 800), width: 800 + next() % 1_000,
        height: 500 + next() % 700)
      context.setFillColor(CGColor(gray: 0.95, alpha: 1))
      context.fill(window)
      context.setFillColor(CGColor(gray: 0.2, alpha: 1))
      var y = Int(window.maxY) - 60
      while y > Int(window.minY) + 20 {
        var x = Int(window.minX) + 30
        while x < Int(window.maxX) - 120 {
          let word = 20 + next() % 90
          context.fill(CGRect(x: x, y: y, width: word, height: 14))
          x += word + 12
        }
        y -= 34
      }
    }
    let image = context.makeImage()!
    let data = NSMutableData()
    let destination = CGImageDestinationCreateWithData(
      data, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(destination, image, nil)
    CGImageDestinationFinalize(destination)
    return data as Data
  }
}
