import AppKit
import SwiftUI
import ToteBenchmarkSupport
import ToteCore
import ToteUI

/// One measured run (R14): the helper's parts over the seeded store, put
/// together as `ToteHelper/main.swift` does, with fakes for the clipboard,
/// keyboard, hotkeys and permissions, and no notch window on the screen.
/// It goes through the states of the brief and prints one `RESULT` line
/// per state. Ids, counts and sizes only, never content (AGENTS.md rule 7).
@MainActor final class MemoryRun {
  struct Options {
    /// Writes `footprint`, `vmmap --summary` and `heap -s` of this process
    /// at each state here (slow; not for the timed runs).
    var inspect: URL?
    /// Hosts the real expanded view (SwiftUI) in a window that is never
    /// shown, to see what its view state adds.
    var hostView = true
    /// R14c: after p3v, 20 text-heavy screenshots are copied and read by
    /// OCR while the expanded view is still open (state p3o).
    var ocrWhileOpen = false
    /// R14c: with `ocrWhileOpen`, copy 20 short texts instead (no OCR), to
    /// tell the open shelf's refresh from OCR.
    var textInsteadOfScreenshots = false
  }

  /// Cards a shelf row shows at once on a 14" screen (1,512 pt / 240 pt).
  static let visibleShelfCards = 7
  /// Copies made in the last state. Every 50th is a screenshot (OCR runs
  /// on it), every 25th a file copy, every 10th a long text.
  static let copies = 1_000

  let folder: BenchFolder
  let options: Options
  let pasteboard = BenchPasteboard()
  let ticker = ManualTicker()
  let pictureCache = PictureCache()
  private(set) var shelf: ShelfModel!
  private(set) var pipeline: CapturePipeline!
  private(set) var ocr: TrackedOCR!
  private(set) var resources: ShelfResources!
  private var assembly: HelperAssembly!
  /// Image card picture keys asked for, with their cost.
  private var thumbnailCosts: [NSObject: Int] = [:]
  /// File cards whose picture was asked for: clip id and first file.
  private var filePictureRequests: [Clip.ID: URL] = [:]
  private var pictures: [Data] = []

  init(folder: BenchFolder, options: Options) {
    self.folder = folder
    self.options = options
  }

  func run() async throws {
    report("p0", "process start: AppKit, no store")
    try start()
    // The first count, the first sweep and the closed shelf's first page
    // run on their own after start.
    await settle(seconds: 3)
    report("p1", "idle: helper started, settings applied, notch never opened")

    shelf.opened()
    await shelf.settle()
    await showPictures(of: Array(shelf.cards.prefix(Self.visibleShelfCards)))
    await settle(seconds: 1)
    report("p2", "shelf open: first page, visible cards' pictures")

    shelf.use(.expand)
    try await scrollToTheEnd()
    await settle(seconds: 1)
    report("p3", "expanded view scrolled to the end")

    var host: (window: NSWindow, view: NSView)?
    if options.hostView {
      host = await hostExpandedView()
      report("p3v", "expanded view drawn (SwiftUI, window never shown)")
    }
    if options.ocrWhileOpen && options.textInsteadOfScreenshots {
      try await copyShortTexts(OCRRun.count)
      await shelf.settle()
      await settle(seconds: 3)
      report("p3t", "\(OCRRun.count) short texts copied, view still open (no OCR)")
    } else if options.ocrWhileOpen {
      // R14c rule A: OCR waits while the notch is open; the reads come
      // after the close (p4o).
      try await copyTextScreenshots(OCRRun.count)
      await shelf.settle()
      await settle(seconds: 3)
      report("p3o", "\(OCRRun.count) text-heavy screenshots copied, view still open")
    }

    host?.window.contentView = nil
    host?.window.close()
    host = nil
    shelf.closed()
    await shelf.settle()
    await settle(seconds: 5)
    report("p4", "closed, 5 s later")
    if options.ocrWhileOpen && !options.textInsteadOfScreenshots {
      await ocr.waitUntilIdle()
      await settle(seconds: 3)
      report("p4o", "the \(OCRRun.count) screenshots read by OCR after the close")
    }

    pictures = (0..<4).map { Seeder.screenshotPNG(variant: $0) }
    let imageCopies = Self.copies / 50
    try await copy(count: Self.copies - imageCopies, images: false)
    await settle(seconds: 2)
    report("p5a", "\(Self.copies - imageCopies) text and file copies later (no OCR yet)")
    try await copy(count: imageCopies, images: true)
    await ocr.waitUntilIdle()
    await shelf.settle()
    await settle(seconds: 3)
    report("p5", "after \(Self.copies) more copies (\(imageCopies) screenshots, OCR done)")

    emptyPictureCache()
    await settle(seconds: 1)
    report("d1", "diagnostic: picture cache emptied")
    malloc_zone_pressure_relief(nil, 0)
    await settle(seconds: 1)
    report("d2", "diagnostic: malloc gave free pages back")
  }

  // MARK: - The helper

  /// `ToteHelper/main.swift`'s `.run` path with fakes for system parts.
  /// The notch windows are not made: they would show on the screen.
  private func start() throws {
    let opened = try ClipStore.openRecoveringDamage(dataDir: folder.data)
    let store = opened.store
    // As the helper: OCR waits while the notch (here: the shelf) is open.
    let ocrHold = OCRHold()
    let ocr = TrackedOCR(worker: OCRWorker.live(store: store, hold: ocrHold))
    self.ocr = ocr
    let pipeline = CapturePipeline(
      pasteboard: pasteboard, frontmost: BenchFrontmost(), clock: SystemCaptureClock(),
      ticker: ticker, store: store, worker: SerialQueueWorker(), sweepTicker: MainRunLoopTicker(),
      ocr: ocr, screenshots: nil)
    self.pipeline = pipeline
    let paster = Paster(
      pasteboard: NoPasteboardWriter(), keystroke: NoKeystroke(),
      accessibility: NoAccessibility(), scheduler: TaskNotchScheduler())
    let exportFolder = try? DiskExportFolder(
      folder: folder.data.appendingPathComponent("exports", isDirectory: true))
    let assembly = HelperAssembly(
      HelperAssembly.Parts(
        store: store, storeError: opened.errorEvent, pipeline: pipeline, dataDir: folder.data,
        paster: paster, exportFolder: exportFolder, hotkeys: NoHotkeys(),
        permissions: {
          ToteProtocol.Permissions(accessibility: .notGranted, screenRecording: .notGranted)
        },
        hostName: "Benchmark", symbols: SystemSymbolCatalog(), makeTools: nil, log: { _ in },
        ocrHold: ocrHold))
    self.assembly = assembly
    shelf = assembly.shelf
    // `ShelfResources.live`, with the shared picture cache kept here so
    // the report can see what it holds.
    let filePictures = FilePictures(maker: QuickLookFilePictures(), cache: pictureCache)
    resources = ShelfResources(
      icons: WorkspaceAppIcons(), thumbnails: ImageIOThumbnails(cache: pictureCache),
      filePictures: filePictures, drag: ShelfDrag(source: StoreDragSource(store: store)),
      pictureMemory: ShelfPictureMemory(cache: pictureCache, filePictures: filePictures))
    // As `NotchWindowController` does.
    shelf.filePictures = resources.filePictures
    shelf.pictureMemory = resources.pictureMemory
    _ = assembly.session.start()
    assembly.start()
    // The host's settings, as the npm client sends them after every start.
    // 90 days keeps the whole seeded history through the first sweep.
    var settings = ToteProtocol.Settings.defaults
    settings.retention = .days90
    let line = try JSONEncoder().encode(
      ToteProtocol.HostMessage.settingsSet(.init(id: "bench", settings: settings)))
    _ = assembly.session.receive(.line(line))
  }

  // MARK: - The states

  /// Holding the arrow key to the end of the history: every page loads,
  /// and every card passes the screen and asks for its picture, as the
  /// grid's cards do when they show.
  private func scrollToTheEnd() async throws {
    var shown = 0
    while true {
      let cards = shelf.cards
      await showPictures(of: Array(cards[shown...]))
      shown = cards.count
      guard let last = cards.last?.id else { break }
      shelf.cardAppeared(last)
      await shelf.settle()
      if shelf.cards.count == cards.count { break }
    }
  }

  /// What a card asks for when it shows: an image card its thumbnail
  /// (`ShelfCardView` reads it while drawing), a file card the picture of
  /// its first file (`.task`). A page's file pictures load together, as a
  /// grid of cards would ask for them.
  private func showPictures(of cards: [ShelfCard]) async {
    let pictures = resources.filePictures!
    var files: [(Clip.ID, URL)] = []
    for card in cards {
      switch card.content {
      case .image(let image?):
        guard let thumbnail = resources.thumbnails.thumbnail(for: image) else { continue }
        let key: NSObject =
          switch image {
          case .file(let url): url as NSURL
          case .data(let data): data as NSData
          }
        // What `ImageIOThumbnails` charges the cache: the decoded bytes.
        let image = thumbnail.cgImage(forProposedRect: nil, context: nil, hints: nil)
        thumbnailCosts[key] = image.map { $0.bytesPerRow * $0.height } ?? 0
      case .files:
        if let url = card.firstFileURL { files.append((card.id, url)) }
      default:
        break
      }
    }
    var loads: [Task<Void, Never>] = []
    for (id, url) in files {
      filePictureRequests[id] = url
      loads.append(Task { @MainActor in _ = await pictures.load(url, size: .card, clipID: id) })
    }
    for load in loads { await load.value }
  }

  /// The real `ShelfView` in its expanded size, in a window that is never
  /// put on the screen, with the selection on the last card so the grid
  /// scrolls to the end.
  private func hostExpandedView() async -> (NSWindow, NSView) {
    let screen = ScreenInfo(
      id: ScreenID(1), key: "BENCH-14", frame: CGRect(x: 0, y: 0, width: 1_512, height: 982),
      safeAreaTop: 32, auxiliaryTopLeftWidth: 664, auxiliaryTopRightWidth: 664)
    let geometry = NotchGeometry.make(for: screen, style: .notch)
    let size = geometry.canvas(for: .expanded).size
    let view = NotchView(geometry: geometry, phase: .open, size: .expanded) { [shelf, resources] in
      ShelfView(
        model: shelf!, cameraWidth: geometry.outline(for: .closed).body.width,
        resources: resources!)
    }
    let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height))
    host.frame = CGRect(origin: .zero, size: size)
    let window = NSWindow(
      contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: true)
    window.isReleasedWhenClosed = false
    window.contentView = host
    host.layoutSubtreeIfNeeded()
    shelf.perform(.move(.last))
    await settle(seconds: 1)
    host.layoutSubtreeIfNeeded()
    // Draw it once, as the window server would ask for.
    if let bitmap = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
      host.cacheDisplay(in: host.bounds, to: bitmap)
    }
    await settle(seconds: 1)
    return (window, host)
  }

  /// Copies made in other apps while the notch is closed: each goes
  /// through the watcher, the rules, detection and the store, and the
  /// closed shelf reloads its first page (`onChange`).
  private func copy(count: Int, images: Bool) async throws {
    let base = pipeline.clipCount
    for index in 0..<count {
      let serial = base + index
      let items: [[PasteboardRepresentation]]
      if images {
        items = [
          [
            .init(
              type: PasteboardType("public.png"),
              data: Seeder.unique(pictures[index % pictures.count], 1_000_000 + serial))
          ]
        ]
      } else if index % 25 == 1 {
        let url = folder.files.appendingPathComponent("copied-\(serial).txt")
        try Data("copied file \(serial)".utf8).write(to: url)
        items = [
          [.init(type: PasteboardType("public.file-url"), data: Data(url.absoluteString.utf8))]
        ]
      } else {
        let text =
          index % 10 == 0
          ? Seeder.longText(serial, bytes: 8_000) : Seeder.shortText(serial) + " copy \(serial)"
        items = [[.init(type: PasteboardType("public.utf8-plain-text"), data: Data(text.utf8))]]
      }
      pasteboard.put(items)
      ticker.fire()
      try await waitFor(clipCount: base + index + 1)
    }
  }

  /// Screenshots full of text copied in another app (R14c), each read by
  /// OCR in the background like any copied image.
  private func copyTextScreenshots(_ count: Int) async throws {
    let base = pipeline.clipCount
    for index in 0..<count {
      let png = try OCRRun.textScreenshot(index)
      pasteboard.put([[.init(type: PasteboardType("public.png"), data: png)]])
      ticker.fire()
      try await waitFor(clipCount: base + index + 1)
    }
  }

  private func copyShortTexts(_ count: Int) async throws {
    let base = pipeline.clipCount
    for index in 0..<count {
      let text = Seeder.shortText(base + index) + " open copy \(index)"
      pasteboard.put([
        [.init(type: PasteboardType("public.utf8-plain-text"), data: Data(text.utf8))]
      ])
      ticker.fire()
      try await waitFor(clipCount: base + index + 1)
    }
  }

  private func waitFor(clipCount: Int) async throws {
    let deadline = ContinuousClock.now + .seconds(30)
    while pipeline.clipCount < clipCount {
      guard ContinuousClock.now < deadline else { throw BenchError.copyNotStored(clipCount) }
      try await Task.sleep(for: .milliseconds(1))
    }
  }

  private func emptyPictureCache() {
    for key in thumbnailCosts.keys { pictureCache.removeObject(forKey: key) }
    for id in filePictureRequests.keys { resources.filePictures?.forget(clipID: id) }
  }

  /// Lets the run loop turn (timers, observation, tasks) for a while.
  private func settle(seconds: Int) async {
    try? await Task.sleep(for: .seconds(seconds))
  }

  // MARK: - Report

  private func report(_ id: String, _ label: String) {
    let reading = MemoryReading.now()
    let cards = shelf?.cards ?? []
    var cardText = 0
    for card in cards {
      cardText += card.title.utf8.count
      switch card.content {
      case .text(let text), .code(let text), .link(let text): cardText += text.utf8.count
      default: break
      }
    }
    var thumbnails = (count: 0, bytes: 0)
    for (key, cost) in thumbnailCosts where pictureCache.object(forKey: key) != nil {
      thumbnails.count += 1
      thumbnails.bytes += cost
    }
    var filePictures = (count: 0, bytes: 0, largest: 0)
    for url in filePictureRequests.values {
      if case .picture(let picture)? = resources?.filePictures?.current(url, size: .card) {
        filePictures.count += 1
        filePictures.bytes += picture.cost
        filePictures.largest = max(filePictures.largest, picture.image.width)
      }
    }
    let fields = [
      "RESULT", id, label, "footprint=\(reading.footprint)", "malloc=\(reading.mallocInUse)",
      "purgeable=\(reading.purgeableInUse)",
      "peak=\(MemoryReading.peakFootprint())",
      "cards=\(cards.count)", "cardText=\(cardText)", "thumbnails=\(thumbnails.count)",
      "thumbnailBytes=\(thumbnails.bytes)", "filePictures=\(filePictures.count)",
      "filePictureBytes=\(filePictures.bytes)", "filePictureWidest=\(filePictures.largest)",
      "clips=\(pipeline?.clipCount ?? 0)",
    ]
    print(fields.joined(separator: "|"))
    fflush(stdout)
    if let inspect = options.inspect { Inspector.capture(id, into: inspect) }
  }
}

enum BenchError: Error, CustomStringConvertible {
  case copyNotStored(Int)
  case usage

  var description: String {
    switch self {
    case .copyNotStored(let count): "copy \(count) was not stored within 30 s"
    case .usage:
      "usage: ToteMemoryBenchmark seed|clean <folder> | measure <folder> [--inspect <dir>]"
        + " [--no-view]"
    }
  }
}
