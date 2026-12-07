import AppKit
import Testing
import ToteCore

@testable import ToteUI

/// Item R2b: the AppKit drag destination passes each call to `NotchDrops`
/// and gives AppKit the answer. A fake `NSDraggingInfo` over a private named
/// pasteboard (never the clipboard, never a real drag); the view is never
/// shown.
@MainActor @Suite struct NotchDropViewTests {
  static let laptop = NotchKeyAbilityTests.laptop
  static let external = NotchKeyAbilityTests.external

  @MainActor final class Rig {
    let model = NotchModel(scheduler: TaskNotchScheduler())
    let taker = FakeTaker()
    let drops: NotchDrops
    let view: NotchDropView
    let content = NSView(frame: CGRect(x: 0, y: 0, width: 400, height: 300))
    let board = NSPasteboard(name: NSPasteboard.Name("tote.test.drop.\(UUID().uuidString)"))

    init() {
      model.update(
        screens: [NotchDropViewTests.laptop, NotchDropViewTests.external],
        settings: NotchScreenSettings())
      drops = NotchDrops(
        notch: model, taker: taker, shelf: nil, frontmost: nil,
        dragPasteboard: SystemPasteboard(board), scheduler: TaskNotchScheduler())
      view = NotchDropView(screen: NotchDropViewTests.laptop.id, drops: drops, content: content)
    }

    func drag(
      _ types: [NSPasteboard.PasteboardType], fromTote: Bool = false,
      allowed: NSDragOperation = [.copy, .link, .generic]
    ) -> FakeDraggingInfo {
      board.clearContents()
      let item = NSPasteboardItem()
      for type in types { item.setString("x", forType: type) }
      board.writeObjects([item])
      return FakeDraggingInfo(
        pasteboard: board, source: fromTote ? self : nil, allowed: allowed)
    }

    deinit {
      MainActor.assumeIsolated { board.releaseGlobally() }
    }
  }

  @MainActor final class FakeTaker: DropTaker {
    private(set) var taken: [[[PasteboardType]]] = []
    var answer = true
    /// What the rules say before the drop; `nil`: nothing known.
    var early: DropOutcome?

    func refusal(types: [[PasteboardType]], sourceApp: SourceApp?) -> DropOutcome? {
      early
    }

    func take(
      _ drop: any DropSource, sourceApp: SourceApp?,
      then done: @escaping @MainActor (DropOutcome) -> Void
    ) -> Bool {
      taken.append(drop.itemTypes() ?? [])
      return answer
    }
  }

  @Test func theViewHoldsTheNotchAndTakesEveryTypeThatOpensTheTarget() {
    let rig = Rig()
    #expect(rig.content.superview === rig.view)
    #expect(rig.content.frame == rig.view.bounds)
    #expect(Set(rig.view.registeredDraggedTypes) == Set(NotchDropView.registeredTypes))
    #expect(rig.view.registeredDraggedTypes.contains(.fileURL))
    #expect(rig.view.registeredDraggedTypes.contains(.string))
    #expect(rig.view.registeredDraggedTypes.contains(.png))
  }

  @Test func aFileFromAnotherAppIsACopyAndOpensTheNotch() {
    let rig = Rig()
    let info = rig.drag([.fileURL])

    #expect(rig.view.draggingEntered(info) == .copy)
    #expect(rig.view.draggingUpdated(info) == .copy)
    #expect(rig.model.phase(on: Self.laptop.id) == .open)
    #expect(rig.drops.look(on: Self.laptop.id) == .target)
    #expect(!rig.model.allowsKey(on: Self.laptop.id))
  }

  /// Round 1 fix 1: refused before the drop (paused): the notch shows why,
  /// and AppKit gets no operation, so no drop happens.
  @Test func aDragToteWillRefuseShowsWhyAndIsNotDropped() {
    let rig = Rig()
    rig.taker.early = .skipped(.rule(.paused))
    let info = rig.drag([.fileURL])

    #expect(rig.view.draggingEntered(info) == [])
    #expect(rig.view.draggingUpdated(info) == [])
    #expect(rig.model.phase(on: Self.laptop.id) == .open)
    #expect(rig.drops.look(on: Self.laptop.id) == .willRefuse(.paused))
  }

  @Test func aDragToteCannotTakeIsRefusedAndOpensNothing() {
    let rig = Rig()
    let info = rig.drag([NSPasteboard.PasteboardType("com.example.private")])

    #expect(rig.view.draggingEntered(info) == [])
    #expect(rig.model.phase(on: Self.laptop.id) == .closed)
  }

  /// S13: a shelf card dragged back onto the notch. AppKit names a source
  /// in this app; the drop does nothing.
  @Test func aDragFromToteIsRefusedAndItsDropDoesNothing() {
    let rig = Rig()
    let info = rig.drag([.fileURL], fromTote: true)

    #expect(rig.view.draggingEntered(info) == [])
    #expect(!rig.view.performDragOperation(info))
    #expect(rig.taker.taken.isEmpty)
    #expect(rig.drops.look(on: Self.laptop.id) == nil)
  }

  @Test func aDropHandsTheDragsPasteboardToTheTaker() {
    let rig = Rig()
    let info = rig.drag([.fileURL, .string])
    _ = rig.view.draggingEntered(info)

    #expect(rig.view.performDragOperation(info))
    #expect(
      rig.taker.taken == [
        [[PasteboardType("public.file-url"), PasteboardType("public.utf8-plain-text")]]
      ])
    rig.taker.answer = false
    #expect(!rig.view.performDragOperation(info))
  }

  @Test(
    arguments: [
      (true, NSDragOperation([.copy, .link, .generic, .move]), NSDragOperation.copy),
      (true, [.link, .generic], .generic),
      (true, [.link], .link),
      (true, [.move], []),
      (true, [], []),
      (false, [.copy], []),
    ] as [(Bool, NSDragOperation, NSDragOperation)])
  func theOperationIsCopyNeverMove(takes: Bool, allowed: NSDragOperation, shown: NSDragOperation) {
    #expect(NotchDropView.operation(takes: takes, allowed: allowed) == shown)
  }

  /// B1's key rule, through the controller's helper: a shelf a drag opened
  /// may not become key; a click on it gives key back.
  @Test func aDragOpenedShelfsPanelsMayNotBecomeKey() {
    let model = NotchModel(scheduler: TaskNotchScheduler())
    model.update(screens: [Self.laptop, Self.external], settings: NotchScreenSettings())
    let pair = NotchKeyAbilityTests.Pair()

    model.openForDrag(on: Self.laptop.id)
    NotchWindowController.applyKeyAbility(
      of: model, on: Self.laptop.id, to: pair.shelf, preview: pair.preview)
    #expect(!pair.shelf.canBecomeKey)
    #expect(!pair.preview.canBecomeKey)

    model.pointerDown(at: CGPoint(x: 756, y: 900))
    NotchWindowController.applyKeyAbility(
      of: model, on: Self.laptop.id, to: pair.shelf, preview: pair.preview)
    #expect(pair.shelf.canBecomeKey)
  }
}

/// Stands in for AppKit's drag info. Only what `NotchDropView` reads is
/// real; the rest answers with neutral values.
final class FakeDraggingInfo: NSObject, NSDraggingInfo {
  let pasteboard: NSPasteboard
  let source: AnyObject?
  let allowed: NSDragOperation

  init(pasteboard: NSPasteboard, source: AnyObject?, allowed: NSDragOperation) {
    self.pasteboard = pasteboard
    self.source = source
    self.allowed = allowed
  }

  var draggingPasteboard: NSPasteboard { pasteboard }
  var draggingSource: Any? { source }
  var draggingSourceOperationMask: NSDragOperation { allowed }
  var draggingDestinationWindow: NSWindow? { nil }
  var draggingLocation: NSPoint { .zero }
  var draggedImageLocation: NSPoint { .zero }
  var draggedImage: NSImage? { nil }
  var draggingSequenceNumber: Int { 1 }
  var draggingFormation: NSDraggingFormation = .default
  var animatesToDestination = false
  var numberOfValidItemsForDrop = 1
  var springLoadingHighlight: NSSpringLoadingHighlight { .none }

  func slideDraggedImage(to screenPoint: NSPoint) {}
  func resetSpringLoading() {}
  func enumerateDraggingItems(
    options enumOpts: NSDraggingItemEnumerationOptions = [], for view: NSView?,
    classes classArray: [AnyClass], searchOptions: [NSPasteboard.ReadingOptionKey: Any] = [:],
    using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void
  ) {}
}
