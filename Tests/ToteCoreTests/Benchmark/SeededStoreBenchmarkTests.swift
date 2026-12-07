import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers

@testable import ToteCore

/// S18 benchmark: a real store on disk (SQLite file plus blob files) seeded
/// with 10,000 clips of every kind, some huge texts, copies of 20,000 files
/// and large images, then every read the shelf, preview, search, paste and
/// OCR make on it. It catches a read that grows with the history (a full
/// scan, a quadratic page load) on the size of history a real user has.
///
/// Budgets follow ENV-3: about 10 x the time measured in a full
/// `swift test` run, never under 250 ms; they catch a blow-up, not noise.
/// Each budget is CPU time, not wall time (ENV-4), so a loaded machine
/// cannot fail it. Sizes and amounts are checked as well as times, because
/// a size check does not depend on the machine at all. The data lives in a temp folder that
/// is deleted after the test, also when it fails.
@Suite(.timeLimit(.minutes(5))) struct SeededStoreBenchmarkTests {
  static let clipCount = 10_000

  // Budgets: about 10 x the time in a full `swift test` run (debug build,
  // 931 tests in parallel; S18), never under 250 ms. Measured: seed 7.4 s;
  // open the shelf 2 ms; slowest of 167 store pages 2 ms; model scroll to
  // the end 1.75 s (slowest page 15 ms); searches 1 to 8 ms ("serv zq",
  // Q9: 8 ms); previews under 1 ms; decode of the 2,400 x 1,600 picture
  // 50 ms; paste slots 2 ms; sweep of about 5,000 clips 0.15 s.
  @Test func tenThousandClipsWithLargeImagesStayFast() async throws {
    try await StoreFixtures.withTemporaryFolder { folder in
      let clock = ManualClock()
      let footprintBefore = Benchmark.footprint()
      let seeded = try Benchmark.measure("seed 10,000 clips", .seconds(60)) {
        try Seed.make(in: folder, clock: clock)
      }
      let store = seeded.store
      #expect(try store.clipCount() == Self.clipCount)
      let source = StoreShelfSource(store: store)

      // The shelf opens: first page, badges, chips.
      let first = try await Benchmark.measure("open the shelf", .milliseconds(500)) {
        let page = try await source.page(SearchQuery(), limit: ShelfModel.pageSize, after: nil)
        _ = try await source.newest(limit: QuickPasteSlot.count)
        _ = try await source.categories()
        return page
      }
      #expect(first.items.count == ShelfModel.pageSize)

      // Scrolling to the end of the history, page after page: each page
      // costs about the same at clip 9,900 as at clip 0, and carries no
      // more text than its cards read.
      var cursor = first.next
      var pages = 1
      var slowest = Work(cpu: .zero, wall: .zero)
      var largestText = 0
      while let next = cursor {
        let (page, work) = try await measureWork {
          try await source.page(SearchQuery(), limit: ShelfModel.pageSize, after: next)
        }
        if work.cpu > slowest.cpu { slowest = work }
        largestText = max(
          largestText,
          page.items.map { max($0.clip.text?.utf8.count ?? 0, $0.clip.ocrText?.utf8.count ?? 0) }
            .max() ?? 0)
        cursor = page.next
        pages += 1
      }
      Benchmark.report("slowest of \(pages) store pages", slowest)
      #expect(pages == (Self.clipCount + ShelfModel.pageSize - 1) / ShelfModel.pageSize)
      expectWork(slowest, within: .milliseconds(500))
      // 4,096 scalars of at most 4 bytes, although 3 clips hold 800 KB.
      #expect(largestText <= 4 * ShelfCard.scanLimit)

      // The same scroll through the shelf model, which builds the cards on
      // the main actor (ShelfModelTests checks that a page builds only its
      // own cards; this is the time it saves). The budget is the main
      // thread's CPU time, where the cards are built; the store pages are
      // read off the main thread and checked above.
      let scroll = await Self.scrollToTheEnd(ShelfModel(source: source, now: { clock.now }))
      Benchmark.report("shelf model: scroll to the end", scroll.total)
      Benchmark.report("shelf model: slowest page", scroll.slowest)
      #expect(scroll.cards == Self.clipCount)
      expectWork(scroll.total, within: .seconds(20))
      print(
        Benchmark.memoryGrowthLine(
          Benchmark.footprint() - footprintBefore, measuredAlone: Benchmark.measuredAlone))

      // A copy of 20,000 files reads as "10,000+ files".
      let files = try store.shelfItems(
        for: [try #require(try store.clip(id: seeded.hugeFileCopy))], fileNameLimit: 3)
      #expect(files.first?.fileCount == ShelfCard.fileCountCap + 1)

      // Search as you type. Q9: a common long term with a rare short one.
      for text in ["invoice", "zq", "serv zq", "@image", "server line"] {
        let query = SearchQuery.parse(text)
        let page = try await Benchmark.measure("search \"\(text)\"", .milliseconds(500)) {
          try await source.page(query, limit: ShelfModel.pageSize, after: nil)
        }
        #expect(!page.items.isEmpty, "no results for \"\(text)\"")
      }

      // The preview panel on the heaviest clips.
      for id in [seeded.hugeText, seeded.hugeFileCopy, seeded.largeImage] {
        let record = try Benchmark.measure("preview of clip \(id)", .milliseconds(500)) {
          try store.previewRecord(clipID: id)
        }
        #expect(record != nil)
      }
      let picture = try #require(try store.previewRecord(clipID: seeded.largeImage))
      let decoded = try Benchmark.measure("decode the large picture", .seconds(1)) {
        PreviewPictureReader.read(
          try #require(picture.pictureSource), byteCount: picture.pictureByteCount)
      }
      #expect(decoded.pixelWidth == Seed.largeImageSize.width)
      #expect(
        (decoded.image?.width ?? .max) <= PreviewLimits.pictureMaxPixelSize
          && (decoded.image?.height ?? .max) <= PreviewLimits.pictureMaxPixelSize)

      // Ctrl+Cmd+0-9 and the OCR queue.
      try Benchmark.measure("paste slots 0 to 9", .milliseconds(250)) {
        for index in 0..<QuickPasteSlot.count { _ = try store.recentContent(at: index) }
      }
      let waiting = try Benchmark.measure("next clip for OCR", .milliseconds(250)) {
        try store.nextClipAwaitingOCR()
      }
      #expect(waiting != nil)

      // The hourly retention sweep, with blob files to remove.
      let deleted = try Benchmark.measure("retention sweep", .seconds(5)) {
        try store.sweep(retention: .days30)
      }
      #expect(deleted > 0)
      #expect(try store.clipCount() == Self.clipCount - deleted)
    }
  }
}

extension SeededStoreBenchmarkTests {
  /// Opens the shelf and shows the last card again and again until every
  /// page is loaded, as a user holding the arrow key would. The work is the
  /// main thread's CPU time (this runs on the main actor, so every read of
  /// it is on the main thread). Other tests' main-actor work that runs in
  /// between counts too; it is small next to the 20 s budget.
  @MainActor static func scrollToTheEnd(_ model: ShelfModel) async -> (
    total: Work, slowest: Work, cards: Int
  ) {
    let clock = ContinuousClock()
    let start = (wall: clock.now, cpu: threadCPUTime())
    model.opened()
    await model.settle()
    var slowest = Work(cpu: .zero, wall: .zero)
    while true {
      let before = model.cards.count
      let pageStart = (wall: clock.now, cpu: threadCPUTime())
      guard let last = model.cards.last?.id else { break }
      model.cardAppeared(last)
      await model.settle()
      let page = Work(cpu: threadCPUTime() - pageStart.cpu, wall: clock.now - pageStart.wall)
      if page.cpu > slowest.cpu { slowest = page }
      if model.cards.count == before { break }
    }
    let total = Work(cpu: threadCPUTime() - start.cpu, wall: clock.now - start.wall)
    return (total, slowest, model.cards.count)
  }
}

/// Measures, checks and prints one step, so a gate log shows the numbers
/// the budgets are set from. Durations and counts only, never content
/// (AGENTS.md rule 7).
enum Benchmark {
  @discardableResult
  static func measure<T>(
    _ what: String, _ budget: Duration, sourceLocation: SourceLocation = #_sourceLocation,
    _ body: () throws -> T
  ) rethrows -> T {
    let (value, work) = try measureWork(body)
    report(what, work)
    expectWork(work, within: budget, sourceLocation: sourceLocation)
    return value
  }

  static func measure<T>(
    _ what: String, _ budget: Duration, isolation: isolated (any Actor)? = #isolation,
    sourceLocation: SourceLocation = #_sourceLocation, _ body: () async throws -> T
  ) async throws -> T {
    let (value, work) = try await measureWork(body)
    report(what, work)
    expectWork(work, within: budget, sourceLocation: sourceLocation)
    return value
  }

  static func report(_ what: String, _ work: Work) {
    print("benchmark: \(what): \(work.cpu) CPU, \(work.wall) wall")
  }

  /// Set to 1 when this benchmark runs alone (`TOTE_MEMORY_REPORT=1 swift
  /// test --filter SeededStoreBenchmarkTests`): only then is the process's
  /// footprint about this test.
  static var measuredAlone: Bool {
    ProcessInfo.processInfo.environment["TOTE_MEMORY_REPORT"] == "1"
  }

  /// The memory line of the gate log (AUDIT nice-to-have 12). In a full run
  /// other tests free memory while this one runs, so the growth printed as
  /// "-607 MB" and read as a bug. Then it says "n/a"; alone, a fall is said
  /// in words, never as a negative growth. The helper's real memory is
  /// measured by `scripts/memory-benchmark.sh` in a process of its own.
  static func memoryGrowthLine(_ bytes: Int, measuredAlone: Bool) -> String {
    let prefix = "benchmark: memory growth: "
    guard measuredAlone else { return prefix + "n/a in a full run (scripts/memory-benchmark.sh)" }
    if bytes < 0 { return prefix + "none (fell by \(-bytes / 1_048_576) MB)" }
    return prefix + "\(bytes / 1_048_576) MB"
  }

  /// The process's physical footprint in bytes, as Activity Monitor shows
  /// "Memory". Only reported: other tests run in the same process at the
  /// same time, so it is not a number a test can hold this one to.
  static func footprint() -> Int {
    var info = task_vm_info_data_t()
    var count = mach_msg_type_number_t(
      MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
    let result = withUnsafeMutablePointer(to: &info) { pointer in
      pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
        task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
      }
    }
    return result == KERN_SUCCESS ? Int(info.phys_footprint) : 0
  }
}

/// The seeded history.
struct Seed {
  var store: ClipStore
  var hugeText: Clip.ID
  var hugeFileCopy: Clip.ID
  var largeImage: Clip.ID

  static let largeImageSize = (width: 2_400, height: 1_600)

  /// 10,000 clips over 60 days, newest last: short and long texts, code,
  /// links, colours, three 800 KB texts, file copies (two of 20,000 files),
  /// small images (blob files) and two large PNGs of 2,400 x 1,600 pixels
  /// of noise, which PNG cannot shrink much. About half the texts hold
  /// "server", one in a hundred holds "zq": the Q9 worst case.
  static func make(in folder: URL, clock: ManualClock) throws -> Seed {
    let store = try ClipStore(dataDir: folder, now: { clock.now })
    let words = [
      "server", "invoice", "deploy", "error", "build", "meeting", "draft", "report", "stack",
      "query", "notes", "budget", "design", "ticket", "release",
    ]
    clock.advance(days: -60)
    let step = 60 * 86_400 / Double(SeededStoreBenchmarkTests.clipCount)
    var hugeText: Clip.ID = 0
    var hugeFileCopy: Clip.ID = 0
    var largeImage: Clip.ID = 0
    let picture = try largePNG()
    for index in 0..<SeededStoreBenchmarkTests.clipCount {
      clock.advance(seconds: step)
      let id: Clip.ID
      switch index % 20 {
      case 0 where index % 2_000 == 0 && index < 6_000:
        let text = String(repeating: "\(words[index % words.count]) line \(index)\n", count: 40_000)
        id = try store.insert(clip(text, kind: .text)).clip.id
        hugeText = id
      case 1:
        var long = ""
        for line in 0..<200 { long += "\(words[(index + line) % words.count]) \(index) \(line) " }
        id = try store.insert(clip(long, kind: .text)).clip.id
      case 2:
        id = try store.insert(clip("func f\(index)() { return \(index) }", kind: .code)).clip.id
      case 3:
        id = try store.insert(clip("https://example.com/page/\(index)", kind: .link)).clip.id
      case 4:
        let hex = String(format: "#%06X", (index * 2_654_435_761) & 0xFF_FFFF)
        id = try store.insert(clip(hex, kind: .color)).clip.id
      case 5:
        let count = index % 5_000 == 5 ? 20_000 : 3
        id = try store.insert(fileClip(index: index, count: count)).clip.id
        if count > 3 { hugeFileCopy = id }
      case 6, 7:
        if index % 5_000 == 6 {
          // Unique bytes: the PNG with one byte changed after its end.
          id = try store.insert(image(picture + Data([UInt8(index % 251)]))).clip.id
          largeImage = id
        } else {
          id = try store.insert(image(smallImage(index))).clip.id
        }
      default:
        var text = "\(words[index % words.count]) \(words[(index / 3) % words.count]) \(index)"
        if index % 2 == 0 { text += " server" }
        if index % 100 == 10 { text += " zq" }
        id = try store.insert(clip(text, kind: .text)).clip.id
      }
      _ = id
    }
    return Seed(
      store: store, hugeText: hugeText, hugeFileCopy: hugeFileCopy, largeImage: largeImage)
  }

  private static func clip(_ text: String, kind: ClipKind) -> NewClip {
    NewClip(
      items: [[.init(type: PasteboardType("public.utf8-plain-text"), data: Data(text.utf8))]],
      kind: kind, text: text, sourceApp: "com.example.editor", sourceAppName: "Editor")
  }

  private static func fileClip(index: Int, count: Int) -> NewClip {
    NewClip(
      items: (0..<count).map { file in
        [
          .init(
            type: PasteboardType("public.file-url"),
            data: Data("file:///Users/ana/Work/\(index)/file-\(file).txt".utf8))
        ]
      },
      kind: .file, text: nil, sourceApp: "com.apple.finder", sourceAppName: "Finder")
  }

  private static func image(_ data: Data) -> NewClip {
    NewClip(
      items: [[.init(type: PasteboardType("public.png"), data: data)]], kind: .image, text: nil,
      sourceApp: "com.apple.screencaptureui", sourceAppName: "Screenshot")
  }

  /// 20 KB of bytes unique to `index`: over the inline limit, so a blob file.
  private static func smallImage(_ index: Int) -> Data {
    var data = Data(count: 20 * 1_024)
    withUnsafeBytes(of: UInt64(index)) { data.replaceSubrange(0..<8, with: $0) }
    return data
  }

  /// A real PNG of noise, so ImageIO has a large picture to decode.
  private static func largePNG() throws -> Data {
    let (width, height) = largeImageSize
    var pixels = [UInt8](repeating: 0, count: width * height * 4)
    var state: UInt32 = 2_463_534_242
    for index in pixels.indices {
      state ^= state << 13
      state ^= state >> 17
      state ^= state << 5
      pixels[index] = index % 4 == 3 ? 255 : UInt8(truncatingIfNeeded: state)
    }
    let image = try pixels.withUnsafeMutableBytes { bytes -> CGImage in
      let context = try #require(
        CGContext(
          data: bytes.baseAddress, width: width, height: height, bitsPerComponent: 8,
          bytesPerRow: width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
      return try #require(context.makeImage())
    }
    let data = NSMutableData()
    let destination = try #require(
      CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil))
    CGImageDestinationAddImage(destination, image, nil)
    #expect(CGImageDestinationFinalize(destination))
    return data as Data
  }
}
