import AppKit
import Foundation
import Testing
import os

@testable import ToteCore
@testable import ToteUI

/// The pasteboard writers a drag hands to AppKit, per kind (BUILD_PLAN S13:
/// "unit test of the item provider contents per type"), and the drag start
/// against a fake launcher. No test starts a real drag, touches a real
/// pasteboard or opens a window.
@MainActor @Suite struct ShelfDragTests {
  static let plain = PasteboardType("public.utf8-plain-text")
  static let rtf = PasteboardType("public.rtf")
  static let html = PasteboardType("public.html")
  static let png = PasteboardType("public.png")
  static let fileURL = PasteboardType("public.file-url")
  static let blobURL = URL(fileURLWithPath: "/data/blobs/ab12")

  static func bytes(_ type: PasteboardType, _ text: String) -> DragRepresentation {
    DragRepresentation(type: type, data: .bytes(Data(text.utf8)))
  }

  static func pb(_ type: PasteboardType) -> NSPasteboard.PasteboardType {
    NSPasteboard.PasteboardType(type.rawValue)
  }

  // MARK: contents per kind

  @Test func textOffersItsTextNow() {
    let offer = DragOffer(
      DragItem(representations: [Self.bytes(Self.plain, "Hello")]), files: FakeDragFiles())
    #expect(offer.types == [Self.pb(Self.plain)])
    #expect(offer.data(for: Self.pb(Self.plain)) == Data("Hello".utf8))
    #expect(offer.options(for: Self.pb(Self.plain)) == [])
  }

  @Test func richTextOffersEveryTypeInOrder() {
    let offer = DragOffer(
      DragItem(representations: [
        Self.bytes(Self.rtf, "{\\rtf1 Hi}"), Self.bytes(Self.html, "<b>Hi</b>"),
        Self.bytes(Self.plain, "Hi"),
      ]), files: FakeDragFiles())
    #expect(offer.types == [Self.pb(Self.rtf), Self.pb(Self.html), Self.pb(Self.plain)])
    #expect(offer.data(for: Self.pb(Self.rtf)) == Data("{\\rtf1 Hi}".utf8))
    #expect(offer.data(for: Self.pb(Self.html)) == Data("<b>Hi</b>".utf8))
  }

  @Test func aBlobIsPromisedAndReadOnlyWhenAsked() {
    let files = FakeDragFiles(contents: [Self.blobURL: Data("big".utf8)])
    let offer = DragOffer(
      DragItem(representations: [DragRepresentation(type: Self.png, data: .blob(Self.blobURL))]),
      files: files)
    #expect(offer.options(for: Self.pb(Self.png)) == .promised)
    #expect(files.reads == [])
    #expect(offer.data(for: Self.pb(Self.png)) == Data("big".utf8))
    #expect(files.reads == [Self.blobURL])
  }

  @Test func aMissingBlobGivesNoData() {
    let offer = DragOffer(
      DragItem(representations: [DragRepresentation(type: Self.png, data: .blob(Self.blobURL))]),
      files: FakeDragFiles())
    #expect(offer.data(for: Self.pb(Self.png)) == nil)
  }

  @Test func aTypeTheItemDoesNotHaveGivesNoData() {
    let offer = DragOffer(
      DragItem(representations: [Self.bytes(Self.plain, "Hi")]), files: FakeDragFiles())
    #expect(offer.data(for: Self.pb(Self.png)) == nil)
  }

  @Test func aFileOffersItsFileURL() {
    let writers = ShelfDrag.writers(
      for: DragPlan(items: [
        DragItem(representations: [Self.bytes(Self.fileURL, "file:///Users/me/Report.pdf")]),
        DragItem(representations: [Self.bytes(Self.fileURL, "file:///Users/me/Notes.txt")]),
      ]), files: FakeDragFiles())
    #expect(writers.count == 2)
    let offers = writers.compactMap { ($0 as? ShelfDragWriter)?.offer }
    #expect(offers.count == 2)
    #expect(
      offers.map { $0.data(for: Self.pb(Self.fileURL)) } == [
        Data("file:///Users/me/Report.pdf".utf8), Data("file:///Users/me/Notes.txt".utf8),
      ])
  }

  @Test func aColourOffersAnNSColor() throws {
    let offer = DragOffer(
      DragItem(representations: [
        Self.bytes(Self.plain, "#FF8000"),
        DragRepresentation(
          type: DragPlanner.colorType,
          data: .color(DetectedColor(red: 1, green: 0.5, blue: 0, alpha: 0.25))),
      ]), files: FakeDragFiles())
    #expect(offer.types == [Self.pb(Self.plain), .color])
    let data = try #require(offer.data(for: .color))
    let color = try #require(
      NSColor(pasteboardPropertyList: data, ofType: .color)?.usingColorSpace(.sRGB))
    #expect(abs(color.redComponent - 1) < 0.001)
    #expect(abs(color.greenComponent - 0.5) < 0.001)
    #expect(abs(color.blueComponent) < 0.001)
    #expect(abs(color.alphaComponent - 0.25) < 0.001)
  }

  @Test func anImageWithAPromiseOffersItsDataAndAFile() throws {
    let writers = ShelfDrag.writers(
      for: DragPlan(items: [
        DragItem(
          representations: [DragRepresentation(type: Self.png, data: .blob(Self.blobURL))],
          filePromise: DragFilePromise(
            fileType: Self.png, fileName: "Image.png", data: .blob(Self.blobURL)))
      ]), files: FakeDragFiles())
    let writer = try #require(writers.first as? ShelfFilePromiseWriter)
    #expect(writer.fileType == "public.png")
    #expect(writer.offer.types == [Self.pb(Self.png)])
    #expect(writer.promise.fileName == "Image.png")
    #expect(writer.delegate === writer.promise)
  }

  // MARK: the writers' NSPasteboardWriting methods

  /// A private pasteboard, only passed to the writers' methods (AppKit's
  /// signatures need one). Nothing is written to it, and it is never the
  /// general pasteboard (the user's clipboard).
  static func withPrivatePasteboard(_ body: (NSPasteboard) throws -> Void) rethrows {
    let pasteboard = NSPasteboard(name: .init("build.sully.tote.tests.\(UUID().uuidString)"))
    defer { pasteboard.releaseGlobally() }
    try body(pasteboard)
  }

  static let imagePlan = DragPlan(items: [
    DragItem(
      representations: [DragRepresentation(type: png, data: .blob(blobURL))],
      filePromise: DragFilePromise(fileType: png, fileName: "Image.png", data: .blob(blobURL)))
  ])

  /// Rule 4 for the largest blobs, and the original types for images: an
  /// image drags as its data types first (Figma, Slack take those), then
  /// the file promise (Finder), and the image bytes are promised, not read
  /// at drag start.
  @Test func theImageWriterOffersItsDataFirstThenThePromise() throws {
    let files = FakeDragFiles(contents: [Self.blobURL: Data("png".utf8)])
    let writer = try #require(
      ShelfDrag.writers(for: Self.imagePlan, files: files).first as? ShelfFilePromiseWriter)
    try Self.withPrivatePasteboard { pasteboard in
      let types = writer.writableTypes(for: pasteboard)
      #expect(types.first == Self.pb(Self.png))
      #expect(types.count > 1)
      // What a plain file promise of the same type offers.
      let plain = NSFilePromiseProvider(fileType: "public.png", delegate: writer.promise)
      let promiseTypes = plain.writableTypes(for: pasteboard)
      #expect(!promiseTypes.isEmpty)
      #expect(Array(types.dropFirst()) == promiseTypes)
      #expect(
        writer.writingOptions(forType: Self.pb(Self.png), pasteboard: pasteboard) == .promised)
      #expect(files.reads == [])
      let data = try #require(writer.pasteboardPropertyList(forType: Self.pb(Self.png)) as? Data)
      #expect(data == Data("png".utf8))
      #expect(files.reads == [Self.blobURL])
    }
  }

  @Test func theDataWriterOffersTheItemsTypesAndPromisesItsBlobs() throws {
    let files = FakeDragFiles(contents: [Self.blobURL: Data("long text".utf8)])
    let plan = DragPlan(items: [
      DragItem(representations: [
        Self.bytes(Self.rtf, "{\\rtf1 Hi}"),
        DragRepresentation(type: Self.plain, data: .blob(Self.blobURL)),
      ])
    ])
    let writer = try #require(
      ShelfDrag.writers(for: plan, files: files).first as? ShelfDragWriter)
    Self.withPrivatePasteboard { pasteboard in
      #expect(writer.writableTypes(for: pasteboard) == [Self.pb(Self.rtf), Self.pb(Self.plain)])
      #expect(writer.writingOptions(forType: Self.pb(Self.rtf), pasteboard: pasteboard) == [])
      #expect(
        writer.writingOptions(forType: Self.pb(Self.plain), pasteboard: pasteboard) == .promised)
      #expect(files.reads == [])
      #expect(
        writer.pasteboardPropertyList(forType: Self.pb(Self.rtf)) as? Data
          == Data("{\\rtf1 Hi}".utf8))
      #expect(
        writer.pasteboardPropertyList(forType: Self.pb(Self.plain)) as? Data
          == Data("long text".utf8))
    }
  }

  // MARK: file promise

  @Test func aPromisedImageFromABlobIsCopied() throws {
    let files = FakeDragFiles(contents: [Self.blobURL: Data("png".utf8)])
    let promise = ShelfFilePromise(
      DragFilePromise(fileType: Self.png, fileName: "Image.png", data: .blob(Self.blobURL)),
      files: files)
    let destination = URL(fileURLWithPath: "/drop/Image.png")
    let error = promise.write(to: destination)
    #expect(error == nil)
    #expect(files.written == [destination: Data("png".utf8)])
  }

  @Test func aPromisedImageFromBytesIsWritten() throws {
    let files = FakeDragFiles()
    let promise = ShelfFilePromise(
      DragFilePromise(fileType: Self.png, fileName: "Image.png", data: .bytes(Data("p".utf8))),
      files: files)
    let destination = URL(fileURLWithPath: "/drop/Image.png")
    #expect(promise.write(to: destination) == nil)
    #expect(files.written == [destination: Data("p".utf8)])
  }

  @Test func aPromiseThatCannotBeWrittenReportsTheError() {
    let files = FakeDragFiles()
    let promise = ShelfFilePromise(
      DragFilePromise(fileType: Self.png, fileName: "Image.png", data: .blob(Self.blobURL)),
      files: files)
    #expect(promise.write(to: URL(fileURLWithPath: "/drop/Image.png")) != nil)
    #expect(files.written.isEmpty)
  }

  /// Finder may already hold a file of that name. The real writer must
  /// never replace a file the user has.
  @Test func theRealFilesNeverOverwrite() throws {
    let folder = FileManager.default.temporaryDirectory
      .appendingPathComponent("tote-drag-tests-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let source = folder.appendingPathComponent("blob")
    let target = folder.appendingPathComponent("Image.png")
    try Data("new".utf8).write(to: source)
    try Data("mine".utf8).write(to: target)
    let files = SystemDragFiles()
    #expect(throws: (any Error).self) { try files.copy(source, to: target) }
    #expect(throws: (any Error).self) { try files.write(Data("new".utf8), to: target) }
    #expect(try Data(contentsOf: target) == Data("mine".utf8))
    let fresh = folder.appendingPathComponent("Image 2.png")
    try files.copy(source, to: fresh)
    #expect(try files.read(fresh) == Data("new".utf8))
  }

  // MARK: drag start

  static var card: ShelfCard {
    ShelfCard(
      ShelfItem(
        clip: ShelfFixtures.clip(7, .text, "Hello", age: 60, app: nil), image: nil,
        fileNames: [], fileCount: 0),
      now: ShelfFixtures.now, slot: nil)
  }

  /// A mouse-dragged event made in the test; never posted.
  static var dragEvent: NSEvent {
    NSEvent.mouseEvent(
      with: .leftMouseDragged, location: CGPoint(x: 100, y: 100), modifierFlags: [],
      timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
  }

  @Test func withoutAMouseEventNoDragStarts() {
    let launcher = FakeDragLauncher()
    let drag = ShelfDrag(
      source: FakeDragSource(plans: [
        7: DragPlan(items: [DragItem(representations: [Self.bytes(Self.plain, "x")])])
      ]), files: FakeDragFiles(), launcher: launcher)
    #expect(
      !drag.start(Self.card, grabbedAt: .zero, event: nil, resources: ShelfFixtures.resources))
    #expect(launcher.launches.isEmpty)
  }

  @Test func theLauncherGetsTheStartingEvent() {
    let launcher = FakeDragLauncher()
    let drag = ShelfDrag(
      source: FakeDragSource(plans: [
        7: DragPlan(items: [DragItem(representations: [Self.bytes(Self.plain, "x")])])
      ]), files: FakeDragFiles(), launcher: launcher)
    let event = Self.dragEvent
    _ = drag.start(Self.card, grabbedAt: .zero, event: event, resources: ShelfFixtures.resources)
    #expect(launcher.launches.first?.event === event)
  }

  @Test func aDragStartsWithOneWriterPerItemAndTheCardPreview() {
    let source = FakeDragSource(
      plans: [
        7: DragPlan(items: [
          DragItem(representations: [Self.bytes(Self.fileURL, "file:///a")]),
          DragItem(representations: [Self.bytes(Self.fileURL, "file:///b")]),
        ])
      ])
    let launcher = FakeDragLauncher()
    let drag = ShelfDrag(source: source, files: FakeDragFiles(), launcher: launcher)
    let started = drag.start(
      Self.card, grabbedAt: CGPoint(x: 40, y: 100), event: Self.dragEvent,
      resources: ShelfFixtures.resources)
    #expect(started)
    #expect(source.asked == [7])
    let launch = launcher.launches.first
    #expect(launcher.launches.count == 1)
    #expect(launch?.writers.count == 2)
    let scale = ShelfDragPreview.scale
    #expect(launch?.preview.size == CGSize(width: 240 * scale, height: 172 * scale))
    // The pointer keeps its spot on the smaller card.
    #expect(launch?.grab == CGPoint(x: 40 * scale, y: 100 * scale))
  }

  @Test func aClipWithNothingToDragDoesNotStart() {
    let launcher = FakeDragLauncher()
    let drag = ShelfDrag(
      source: FakeDragSource(plans: [:]), files: FakeDragFiles(), launcher: launcher)
    #expect(
      !drag.start(
        Self.card, grabbedAt: .zero, event: Self.dragEvent, resources: ShelfFixtures.resources))
    #expect(launcher.launches.isEmpty)
  }

  @Test func aStoreErrorDoesNotStart() {
    let launcher = FakeDragLauncher()
    let drag = ShelfDrag(
      source: FakeDragSource(fails: true), files: FakeDragFiles(), launcher: launcher)
    #expect(
      !drag.start(
        Self.card, grabbedAt: .zero, event: Self.dragEvent, resources: ShelfFixtures.resources))
    #expect(launcher.launches.isEmpty)
  }

  @Test func aGrabOutsideTheCardIsKeptOnThePreview() {
    let launcher = FakeDragLauncher()
    let drag = ShelfDrag(
      source: FakeDragSource(plans: [
        7: DragPlan(items: [DragItem(representations: [Self.bytes(Self.plain, "x")])])
      ]),
      files: FakeDragFiles(), launcher: launcher)
    _ = drag.start(
      Self.card, grabbedAt: CGPoint(x: -20, y: 900), event: Self.dragEvent,
      resources: ShelfFixtures.resources)
    let scale = ShelfDragPreview.scale
    #expect(launcher.launches.first?.grab == CGPoint(x: 0, y: 172 * scale))
  }

  // MARK: launcher geometry

  @Test(arguments: [true, false])
  func thePreviewSitsUnderThePointerAtTheGrabPoint(flipped: Bool) {
    let frame = AppKitDragLauncher.draggingFrame(
      pointer: CGPoint(x: 500, y: 200), grab: CGPoint(x: 30, y: 20),
      size: CGSize(width: 180, height: 129), flipped: flipped)
    // Grab is measured from the top-left corner of the preview.
    if flipped {
      #expect(frame == CGRect(x: 470, y: 180, width: 180, height: 129))
    } else {
      #expect(frame == CGRect(x: 470, y: 200 - 129 + 20, width: 180, height: 129))
    }
  }

  @Test func dropsOutsideTheAppCopyAndNeverMove() {
    let launcher = AppKitDragLauncher()
    #expect(AppKitDragLauncher.operations(for: .outsideApplication) == .copy)
    #expect(AppKitDragLauncher.operations(for: .withinApplication) == [])
    _ = launcher
  }
}

// MARK: fakes

final class FakeDragFiles: ShelfDragFiles, Sendable {
  private struct State {
    var contents: [URL: Data]
    var reads: [URL] = []
    var written: [URL: Data] = [:]
  }
  private let state: OSAllocatedUnfairLock<State>

  init(contents: [URL: Data] = [:]) {
    state = OSAllocatedUnfairLock(initialState: State(contents: contents))
  }

  var reads: [URL] { state.withLock { $0.reads } }
  var written: [URL: Data] { state.withLock { $0.written } }

  func read(_ url: URL) throws -> Data {
    try state.withLock { state in
      state.reads.append(url)
      guard let data = state.contents[url] else { throw CocoaError(.fileNoSuchFile) }
      return data
    }
  }

  func write(_ data: Data, to url: URL) throws {
    state.withLock { $0.written[url] = data }
  }

  func copy(_ source: URL, to destination: URL) throws {
    try state.withLock { state in
      guard let data = state.contents[source] else { throw CocoaError(.fileNoSuchFile) }
      state.written[destination] = data
    }
  }
}

final class FakeDragSource: DragSource, Sendable {
  let plans: [Clip.ID: DragPlan]
  let fails: Bool
  private let log = OSAllocatedUnfairLock<[Clip.ID]>(initialState: [])

  init(plans: [Clip.ID: DragPlan] = [:], fails: Bool = false) {
    self.plans = plans
    self.fails = fails
  }

  var asked: [Clip.ID] { log.withLock { $0 } }

  func dragPlan(for clipID: Clip.ID) throws -> DragPlan? {
    log.withLock { $0.append(clipID) }
    if fails { throw CocoaError(.fileReadUnknown) }
    return plans[clipID]
  }
}

@MainActor final class FakeDragLauncher: ShelfDragLauncher {
  struct Launch {
    let writers: [any NSPasteboardWriting]
    let preview: NSImage
    let grab: CGPoint
    let event: NSEvent
  }
  var launches: [Launch] = []
  var accepts = true

  func begin(
    _ writers: [any NSPasteboardWriting], preview: NSImage, grab: CGPoint, event: NSEvent
  ) -> Bool {
    launches.append(Launch(writers: writers, preview: preview, grab: grab, event: event))
    return accepts
  }
}
