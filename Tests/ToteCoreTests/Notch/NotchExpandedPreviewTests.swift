import CoreGraphics
import Foundation
import Testing

@testable import ToteCore

/// S11's preview panel with S12's expanded view (review round 1, merge):
/// the 560 pt expanded shape covers the preview's place, so the preview
/// hides while expanded; the shelf panel never takes clicks meant for the
/// preview; Esc closes the category editor first, then notch and preview.
@MainActor @Suite struct NotchExpandedPreviewTests {
  /// 14-inch: shelf body y 682..982, preview x 386..1126 y 334..674,
  /// expanded body y 422..982.
  static let inPreviewAndGrid = CGPoint(x: 700, y: 500)
  static let inPreviewOnly = CGPoint(x: 700, y: 380)
  static let inShelf = CGPoint(x: 500, y: 800)

  func openInteraction() -> NotchInteraction {
    var notch = NotchInteraction(
      geometry: .make(for: ScreenFixtures.macBookPro14, style: .notch))
    _ = notch.handle(.openRequested)
    _ = notch.handle(.pointerMoved(Self.inShelf))
    _ = notch.handle(.previewChanged(shown: true))
    return notch
  }

  @Test func thePreviewMayShowOnlyUnderTheOpenShelf() {
    var notch = NotchInteraction(
      geometry: .make(for: ScreenFixtures.macBookPro14, style: .notch))
    #expect(!notch.canShowPreview)
    _ = notch.handle(.openRequested)
    #expect(notch.canShowPreview)
    _ = notch.handle(.resizeRequested(.expanded))
    #expect(!notch.canShowPreview)
    _ = notch.handle(.resizeRequested(.shelf))
    #expect(notch.canShowPreview)
  }

  @Test func aScreenTooShortForAPreviewNeverShowsOne() {
    let short = ScreenInfo(
      id: ScreenID(9), key: "SHORT", frame: CGRect(x: 0, y: 0, width: 1280, height: 460),
      safeAreaTop: 0, auxiliaryTopLeftWidth: nil, auxiliaryTopRightWidth: nil)
    var notch = NotchInteraction(geometry: .make(for: short, style: .pill))
    _ = notch.handle(.openRequested)
    #expect(!notch.canShowPreview)
  }

  /// Expanded, the preview's place below the grid is outside, even if the
  /// controller has not hidden the preview yet.
  @Test func expandedThePreviewPlaceIsNotInside() {
    var notch = openInteraction()
    _ = notch.handle(.pointerMoved(Self.inPreviewOnly))
    #expect(notch.pointerInside)
    _ = notch.handle(.pointerMoved(Self.inShelf))
    _ = notch.handle(.resizeRequested(.expanded))
    #expect(
      notch.handle(.pointerMoved(Self.inPreviewOnly)) == [
        .start(.leave, after: NotchTiming.leaveDelay)
      ])
  }

  /// The shelf panel's clear lower part lies under the preview panel. It
  /// must let the preview have those clicks.
  @Test func theShelfPanelTakesTheMouseOnItsShapeNotOnThePreview() {
    var notch = openInteraction()
    _ = notch.handle(.pointerMoved(Self.inPreviewAndGrid))
    #expect(notch.pointerInside, "the preview counts as inside: no leave delay")
    #expect(!notch.acceptsMouse)
    _ = notch.handle(.pointerMoved(Self.inShelf))
    #expect(notch.acceptsMouse)
  }

  @Test func theModelTellsTheControllerWhetherThePreviewMayShow() {
    let model = NotchModel(scheduler: FakeScheduler())
    let laptop = ScreenFixtures.macBookPro14
    model.update(screens: [laptop], settings: NotchScreenSettings())
    #expect(!model.canShowPreview(on: laptop.id))
    model.openFromShortcut(pointerAt: Self.inShelf)
    #expect(model.canShowPreview(on: laptop.id))
    model.resize(to: .expanded)
    #expect(!model.canShowPreview(on: laptop.id))
    #expect(!model.canShowPreview(on: ScreenID(404)))
  }

  // MARK: Esc, one order for both panels

  @Test func escClosesTheEditorFirstThenTheNotch() async {
    let laptop = ScreenFixtures.macBookPro14
    let notch = NotchModel(scheduler: FakeScheduler())
    notch.update(screens: [laptop], settings: NotchScreenSettings())
    let shelf = ShelfModel(
      source: FakeShelfSource(ShelfModelTests.clips(3)), now: { ShelfModelTests.now },
      calendar: ShelfModelTests.calendar)
    notch.openFromShortcut(pointerAt: Self.inShelf)
    shelf.opened()
    await shelf.settle()
    shelf.perform(.togglePreview)
    shelf.newCategory()

    notch.escape(after: shelf)
    #expect(shelf.editor == nil)
    #expect(notch.phase(on: laptop.id) == .open)
    #expect(shelf.previewed != nil)

    notch.escape(after: shelf)
    #expect(notch.phase(on: laptop.id) == .closed)
  }

  @Test func escWithNoShelfClosesTheNotch() {
    let laptop = ScreenFixtures.macBookPro14
    let notch = NotchModel(scheduler: FakeScheduler())
    notch.update(screens: [laptop], settings: NotchScreenSettings())
    notch.openFromShortcut(pointerAt: Self.inShelf)
    notch.escape(after: nil)
    #expect(notch.phase(on: laptop.id) == .closed)
  }
}
