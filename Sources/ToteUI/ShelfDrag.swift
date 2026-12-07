import AppKit
import SwiftUI
import ToteCore

// Drag-out (BUILD_PLAN S13). What a card offers is `DragPlanner`'s choice
// (ToteCore); this file only turns a `DragPlan` into AppKit pasteboard
// writers and starts the session. The real session (`AppKitDragLauncher`)
// and the file system (`ShelfDragFiles`) sit behind protocols, so tests use
// fakes and never start a real drag.

/// The file reads and writes a drag needs (AGENTS.md rule 2). Called from
/// AppKit's pasteboard and file promise queues, so it must be `Sendable`.
public protocol ShelfDragFiles: Sendable {
  func read(_ url: URL) throws -> Data
  /// Must fail when `url` exists: a drop must never replace a user's file.
  func write(_ data: Data, to url: URL) throws
  /// Must fail when `destination` exists, for the same reason.
  func copy(_ source: URL, to destination: URL) throws
}

public struct SystemDragFiles: ShelfDragFiles {
  public init() {}

  public func read(_ url: URL) throws -> Data {
    try Data(contentsOf: url, options: .mappedIfSafe)
  }

  public func write(_ data: Data, to url: URL) throws {
    try data.write(to: url, options: .withoutOverwriting)
  }

  public func copy(_ source: URL, to destination: URL) throws {
    // `copyItem` fails when the destination exists. It clones on APFS, so a
    // 200 MB screenshot costs no extra disk space or time.
    try FileManager.default.copyItem(at: source, to: destination)
  }
}

/// The types and bytes of one dragged item, shared by both writers.
struct DragOffer: Sendable {
  let item: DragItem
  let files: any ShelfDragFiles

  init(_ item: DragItem, files: any ShelfDragFiles) {
    self.item = item
    self.files = files
  }

  var types: [NSPasteboard.PasteboardType] {
    item.representations.map { NSPasteboard.PasteboardType($0.type.rawValue) }
  }

  /// A blob is promised: AppKit asks for its bytes only when the drop
  /// target wants that type, so the drag start never reads a large file.
  func options(for type: NSPasteboard.PasteboardType) -> NSPasteboard.WritingOptions {
    guard case .blob = representation(for: type)?.data else { return [] }
    return .promised
  }

  /// `nil` when the item has no such type or its blob cannot be read (the
  /// sweep removed it). The drop target then sees no data for that type.
  func data(for type: NSPasteboard.PasteboardType) -> Data? {
    guard let representation = representation(for: type) else { return nil }
    switch representation.data {
    case .bytes(let data):
      return data
    case .blob(let url):
      return try? files.read(url)
    case .color(let color):
      let value = NSColor(
        srgbRed: color.red, green: color.green, blue: color.blue, alpha: color.alpha)
      return value.pasteboardPropertyList(forType: .color) as? Data
    }
  }

  private func representation(for type: NSPasteboard.PasteboardType) -> DragRepresentation? {
    item.representations.first { $0.type.rawValue == type.rawValue }
  }
}

/// A dragged item that is not promised as a file: text, a file URL, a
/// colour.
final class ShelfDragWriter: NSObject, NSPasteboardWriting, Sendable {
  let offer: DragOffer

  init(_ offer: DragOffer) {
    self.offer = offer
  }

  func writableTypes(for pasteboard: NSPasteboard) -> [NSPasteboard.PasteboardType] {
    offer.types
  }

  func writingOptions(forType type: NSPasteboard.PasteboardType, pasteboard: NSPasteboard)
    -> NSPasteboard.WritingOptions
  {
    offer.options(for: type)
  }

  func pasteboardPropertyList(forType type: NSPasteboard.PasteboardType) -> Any? {
    offer.data(for: type)
  }
}

/// An image item: its data types, so an app that takes image data gets
/// the original bytes, plus a file promise for Finder and the Desktop.
final class ShelfFilePromiseWriter: NSFilePromiseProvider, @unchecked Sendable {
  // @unchecked: NSFilePromiseProvider is not Sendable. Our own stored
  // properties are `let`s of Sendable types; the inherited `fileType` and
  // `delegate` are set once in init and never changed after.
  let offer: DragOffer
  /// Held strongly: `NSFilePromiseProvider.delegate` is weak.
  let promise: ShelfFilePromise

  init(_ offer: DragOffer, promise: ShelfFilePromise) {
    self.offer = offer
    self.promise = promise
    super.init()
    fileType = promise.fileType
    delegate = promise
  }

  /// The original data types first, as on paste; the promise types after.
  override func writableTypes(for pasteboard: NSPasteboard) -> [NSPasteboard.PasteboardType] {
    offer.types + super.writableTypes(for: pasteboard).filter { !offer.types.contains($0) }
  }

  override func writingOptions(
    forType type: NSPasteboard.PasteboardType, pasteboard: NSPasteboard
  ) -> NSPasteboard.WritingOptions {
    offer.types.contains(type)
      ? offer.options(for: type) : super.writingOptions(forType: type, pasteboard: pasteboard)
  }

  override func pasteboardPropertyList(forType type: NSPasteboard.PasteboardType) -> Any? {
    offer.types.contains(type) ? offer.data(for: type) : super.pasteboardPropertyList(forType: type)
  }
}

/// Writes the promised file where the drop target asks.
final class ShelfFilePromise: NSObject, NSFilePromiseProviderDelegate, Sendable {
  let fileType: String
  let fileName: String
  private let data: DragData
  private let files: any ShelfDragFiles
  /// Off the main thread: copying a large screenshot must not stall the
  /// shelf's animation.
  private static let queue: OperationQueue = {
    let queue = OperationQueue()
    queue.qualityOfService = .userInitiated
    return queue
  }()

  init(_ promise: DragFilePromise, files: any ShelfDragFiles) {
    fileType = promise.fileType.rawValue
    fileName = promise.fileName
    data = promise.data
    self.files = files
  }

  /// Writes the file. Returns the error for the drop target, or `nil`.
  /// AppKit calls it on `queue`, never on the main thread.
  func write(to url: URL) -> (any Error)? {
    do {
      switch data {
      case .bytes(let bytes): try files.write(bytes, to: url)
      case .blob(let blob): try files.copy(blob, to: url)
      case .color: throw CocoaError(.fileWriteUnknown)
      }
      return nil
    } catch {
      return error
    }
  }

  func filePromiseProvider(_ provider: NSFilePromiseProvider, fileNameForType fileType: String)
    -> String
  {
    fileName
  }

  func filePromiseProvider(
    _ provider: NSFilePromiseProvider, writePromiseTo url: URL,
    completionHandler: @escaping @Sendable ((any Error)?) -> Void
  ) {
    completionHandler(write(to: url))
  }

  func operationQueue(for provider: NSFilePromiseProvider) -> OperationQueue {
    Self.queue
  }
}

/// Starts the real AppKit drag session. Behind a protocol so tests check
/// what would be dragged without a real drag.
@MainActor public protocol ShelfDragLauncher {
  /// `grab` is the pointer's spot on `preview`, from its top-left corner.
  /// `event` is the mouse-down or mouse-dragged event that starts the drag
  /// (AppKit needs it); the caller passes it so an event monitor can start
  /// a drag too, not only a SwiftUI gesture. Returns `false` when no drag
  /// could start.
  func begin(
    _ writers: [any NSPasteboardWriting], preview: NSImage, grab: CGPoint, event: NSEvent
  ) -> Bool
}

/// Begins the session from the given mouse event (a drag can only start
/// inside one) in that event's window, and is the session's source.
@MainActor public final class AppKitDragLauncher: NSObject, ShelfDragLauncher, NSDraggingSource {
  override public init() {}

  public func begin(
    _ writers: [any NSPasteboardWriting], preview: NSImage, grab: CGPoint, event: NSEvent
  ) -> Bool {
    guard event.type == .leftMouseDragged || event.type == .leftMouseDown,
      let view = event.window?.contentView, !writers.isEmpty
    else { return false }
    let frame = Self.draggingFrame(
      pointer: view.convert(event.locationInWindow, from: nil), grab: grab, size: preview.size,
      flipped: view.isFlipped)
    let items = writers.enumerated().map { index, writer in
      let item = NSDraggingItem(pasteboardWriter: writer)
      // One card picture; the other items of a multi-file copy ride under
      // it, and macOS adds the item count badge.
      item.setDraggingFrame(frame, contents: index == 0 ? preview : nil)
      return item
    }
    let session = view.beginDraggingSession(with: items, event: event, source: self)
    session.animatesToStartingPositionsOnCancelOrFail = true
    return true
  }

  /// The preview's frame in the view, so the pointer sits at `grab`.
  nonisolated static func draggingFrame(
    pointer: CGPoint, grab: CGPoint, size: CGSize, flipped: Bool
  ) -> CGRect {
    let y = flipped ? pointer.y - grab.y : pointer.y - (size.height - grab.y)
    return CGRect(origin: CGPoint(x: pointer.x - grab.x, y: y), size: size)
  }

  /// Copy only, never move: a file URL dropped in Finder with "move" would
  /// move the user's original file out of its folder. No drop on Tote
  /// itself: a card dragged back onto the notch does nothing (R2b's drop
  /// target refuses a drag from this app too).
  nonisolated static func operations(for context: NSDraggingContext) -> NSDragOperation {
    context == .outsideApplication ? .copy : []
  }

  public nonisolated func draggingSession(
    _ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext
  ) -> NSDragOperation {
    Self.operations(for: context)
  }
}

/// Starts a drag of one card: reads its plan, builds the writers and the
/// preview, and hands them to the launcher.
@MainActor public final class ShelfDrag {
  private let source: any DragSource
  private let files: any ShelfDragFiles
  private let launcher: any ShelfDragLauncher

  public init(
    source: any DragSource, files: any ShelfDragFiles = SystemDragFiles(),
    launcher: any ShelfDragLauncher = AppKitDragLauncher()
  ) {
    self.source = source
    self.files = files
    self.launcher = launcher
  }

  /// `point` is where the pointer went down on the card, from its top-left
  /// corner; `event` is the mouse event that starts the drag. Returns
  /// `false` when nothing was dragged: no event, the clip is gone, has
  /// nothing to offer, or the store could not be read. The card then stays
  /// put; the error text is not kept (it may name a file).
  @discardableResult
  public func start(
    _ card: ShelfCard, grabbedAt point: CGPoint, event: NSEvent?, resources: ShelfResources
  ) -> Bool {
    guard let event, let plan = try? source.dragPlan(for: card.id) else { return false }
    let scale = ShelfDragPreview.scale
    let size = resources.theme.cardSize
    let renderer = ImageRenderer(content: ShelfDragPreview(card: card, resources: resources))
    renderer.scale = NSScreen.main?.backingScaleFactor ?? 2
    guard let preview = renderer.nsImage else { return false }
    let grab = CGPoint(
      x: min(max(point.x, 0), size.width) * scale, y: min(max(point.y, 0), size.height) * scale)
    return launcher.begin(
      Self.writers(for: plan, files: files), preview: preview, grab: grab, event: event)
  }

  nonisolated static func writers(for plan: DragPlan, files: any ShelfDragFiles)
    -> [any NSPasteboardWriting]
  {
    plan.items.map { item in
      let offer = DragOffer(item, files: files)
      if let promise = item.filePromise {
        return ShelfFilePromiseWriter(offer, promise: ShelfFilePromise(promise, files: files))
      }
      return ShelfDragWriter(offer)
    }
  }
}

/// The picture under the pointer while a card is dragged: the card as it
/// sits on the shelf, without the selection outline or hover buttons, a
/// little smaller so the drop target stays visible around it.
struct ShelfDragPreview: View {
  static let scale: CGFloat = 0.75

  let card: ShelfCard
  let resources: ShelfResources

  var body: some View {
    let size = resources.theme.cardSize
    ShelfCardView(card: card, isSelected: false, showsButtons: false, resources: resources)
      .scaleEffect(Self.scale, anchor: .topLeading)
      .frame(
        width: size.width * Self.scale, height: size.height * Self.scale, alignment: .topLeading)
  }
}

extension View {
  /// Lets the card be dragged into another app when the shelf has a
  /// `ShelfDrag`. A click (no movement) still reaches the card's tap.
  func shelfCardDrag(_ card: ShelfCard, resources: ShelfResources) -> some View {
    modifier(ShelfCardDragModifier(card: card, resources: resources))
  }
}

private struct ShelfCardDragModifier: ViewModifier {
  let card: ShelfCard
  let resources: ShelfResources
  /// Resets for every new gesture. AppKit's session takes the mouse-up, so
  /// the gesture may never see its end; a plain `@State` flag would stay
  /// set and block the next drag.
  @GestureState private var started = false

  func body(content: Content) -> some View {
    if let drag = resources.drag {
      content.gesture(
        DragGesture(minimumDistance: 4)
          .updating($started) { value, started, _ in
            guard !started else { return }
            started = true
            // The mouse-dragged event SwiftUI is handling right now.
            drag.start(
              card, grabbedAt: value.startLocation, event: NSApp.currentEvent,
              resources: resources)
          })
    } else {
      content
    }
  }
}
