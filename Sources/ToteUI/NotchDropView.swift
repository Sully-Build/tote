import AppKit
import ToteCore

/// The notch panel's content view when drops are on (item R2b): AppKit's
/// drag destination, around the SwiftUI notch. It decides nothing: each
/// AppKit call goes to `NotchDrops` with the drag's type list (or, on the
/// drop, the drag's pasteboard), and AppKit gets the answer back.
///
/// The panel takes drags only where it takes the mouse (on the shape, as
/// `NotchModel.acceptsMouse(on:)` says); over its clear parts the drag
/// reaches the app below. No new permission: a drag destination needs none.
final class NotchDropView: NSView {
  let screen: ScreenID
  let drops: NotchDrops

  init(screen: ScreenID, drops: NotchDrops, content: NSView) {
    self.screen = screen
    self.drops = drops
    super.init(frame: content.frame)
    content.frame = bounds
    content.autoresizingMask = [.width, .height]
    addSubview(content)
    registerForDraggedTypes(Self.registeredTypes)
  }

  @available(*, unavailable)
  required init?(coder: NSCoder) { fatalError("not used") }

  static var registeredTypes: [NSPasteboard.PasteboardType] {
    DragIn.registeredTypes.map { NSPasteboard.PasteboardType($0.rawValue) }
  }

  override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
    answer(sender)
  }

  override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
    answer(sender)
  }

  override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
    drops.drop(
      SystemPasteboard(sender.draggingPasteboard), on: screen,
      fromTote: sender.draggingSource != nil)
  }

  /// A drag from this app (a shelf card, S13) has a source here; one from
  /// another app has none.
  private func answer(_ sender: any NSDraggingInfo) -> NSDragOperation {
    let types = SystemPasteboard(sender.draggingPasteboard).itemTypes() ?? []
    let takes = drops.dragOver(
      types: types, fromTote: sender.draggingSource != nil, on: screen)
    return Self.operation(takes: takes, allowed: sender.draggingSourceOperationMask)
  }

  /// The operation to show: copy when the source allows it (Tote keeps a
  /// link or a copy; the source's file never moves), else the closest one
  /// it allows. Never `.move`: a Finder file dropped with "move" would
  /// leave its folder.
  static func operation(takes: Bool, allowed: NSDragOperation) -> NSDragOperation {
    guard takes else { return [] }
    for operation in [NSDragOperation.copy, .generic, .link] where allowed.contains(operation) {
      return operation
    }
    return []
  }
}
