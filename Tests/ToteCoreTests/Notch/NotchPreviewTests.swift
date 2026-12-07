import CoreGraphics
import Testing

@testable import ToteCore

/// The preview panel's place under the open shelf, and how it counts as
/// part of the notch for leaving and clicking outside (BUILD_PLAN S11:
/// "second black panel under the shelf"). Rects are worked by hand from
/// the fixtures and the sizes in `NotchMetrics`' doc comments.
@MainActor @Suite struct NotchPreviewTests {
  // MARK: geometry

  @Test func theNotchPreviewSitsUnderTheShelfInsetAndBelowAGap() {
    let notch = NotchGeometry.make(for: ScreenFixtures.macBookPro14, style: .notch)
    // Open body x 378..1134, bottom y 682. Inset 8 each side: x 386, 740
    // wide. Gap 8: top at 674. Height 340: bottom at 334.
    #expect(notch.previewFrame == CGRect(x: 386, y: 334, width: 740, height: 340))
  }

  @Test func thePillPreviewSitsUnderTheOpenPill() {
    let pill = NotchGeometry.make(for: ScreenFixtures.external27, style: .pill)
    // Open pill x 2152..3432, bottom y 1138: x 2160, 1264 wide, top 1130.
    #expect(pill.previewFrame == CGRect(x: 2160, y: 790, width: 1264, height: 340))
  }

  static func shortScreen(height: CGFloat) -> ScreenInfo {
    ScreenInfo(
      id: ScreenID(9), key: "SHORT", frame: CGRect(x: 0, y: 0, width: 1280, height: height),
      safeAreaTop: 0, auxiliaryTopLeftWidth: nil, auxiliaryTopRightWidth: nil)
  }

  @Test func onAShortScreenThePreviewShrinksToTheSpaceLeft() {
    // Pill top 598, open bottom 298, preview top 290, 16 kept clear at the
    // screen bottom: 274 high.
    let geometry = NotchGeometry.make(for: Self.shortScreen(height: 600), style: .pill)
    #expect(geometry.previewFrame == CGRect(x: 328, y: 16, width: 624, height: 274))
  }

  @Test func whenEvenTheSmallestPreviewDoesNotFitThereIsNone() {
    // Preview top 150, only 134 left: under the 160 minimum.
    let geometry = NotchGeometry.make(for: Self.shortScreen(height: 460), style: .pill)
    #expect(geometry.previewFrame == nil)
  }

  // MARK: interaction

  /// In the 14-inch preview frame (x 386..1126, y 334..674).
  static let inPreview = CGPoint(x: 700, y: 500)
  /// Between the shelf (bottom 682) and the preview (top 674).
  static let inGap = CGPoint(x: 700, y: 678)
  static let inShelf = CGPoint(x: 500, y: 800)
  static let farAway = CGPoint(x: 100, y: 100)

  func openInteraction(previewShown: Bool) -> NotchInteraction {
    var notch = NotchInteraction(
      geometry: .make(for: ScreenFixtures.macBookPro14, style: .notch))
    _ = notch.handle(.openRequested)
    _ = notch.handle(.pointerMoved(Self.inShelf))
    _ = notch.handle(.previewChanged(shown: previewShown))
    return notch
  }

  @Test func movingIntoTheShownPreviewIsNotLeaving() {
    var notch = openInteraction(previewShown: true)
    #expect(
      notch.handle(.pointerMoved(Self.inGap)) == [.start(.leave, after: .milliseconds(400))])
    #expect(notch.handle(.pointerMoved(Self.inPreview)) == [.cancel(.leave)])
    #expect(notch.pointerInside)
  }

  @Test func withoutThePreviewItsPlaceIsOutside() {
    var notch = openInteraction(previewShown: false)
    #expect(
      notch.handle(.pointerMoved(Self.inPreview)) == [.start(.leave, after: .milliseconds(400))])
  }

  @Test func aClickInTheShownPreviewKeepsTheShelfOpen() {
    var notch = openInteraction(previewShown: true)
    #expect(notch.handle(.pointerDown(Self.inPreview)) == [])
    #expect(notch.phase == .open)
    // A click in the gap is a click outside.
    _ = notch.handle(.pointerDown(Self.inGap))
    #expect(notch.phase == .closed)
  }

  @Test func thePreviewClosingUnderThePointerStartsTheLeaveDelay() {
    var notch = openInteraction(previewShown: true)
    _ = notch.handle(.pointerMoved(Self.inPreview))
    #expect(
      notch.handle(.previewChanged(shown: false)) == [.start(.leave, after: .milliseconds(400))])
    #expect(!notch.pointerInside)
    // And it opening under the pointer again cancels it.
    #expect(notch.handle(.previewChanged(shown: true)) == [.cancel(.leave)])
  }

  @Test func theShownPreviewDoesNotCountWhileTheNotchIsClosed() {
    var notch = openInteraction(previewShown: true)
    _ = notch.handle(.escape)
    _ = notch.handle(.pointerMoved(Self.inPreview))
    #expect(!notch.pointerInside)
    #expect(!notch.acceptsMouse)
    // A click there does not open the notch either.
    _ = notch.handle(.pointerDown(Self.inPreview))
    #expect(notch.phase == .closed)
  }

  // MARK: model

  @Test func theModelSetsThePreviewPerScreen() {
    let scheduler = FakeScheduler()
    let model = NotchModel(scheduler: scheduler)
    let laptop = ScreenFixtures.macBookPro14
    model.update(screens: [laptop, ScreenFixtures.external27], settings: NotchScreenSettings())
    model.openFromShortcut(pointerAt: Self.inShelf)
    model.setPreviewShown(true, on: laptop.id)
    #expect(model.isPreviewShown(on: laptop.id))
    #expect(!model.isPreviewShown(on: ScreenFixtures.external27.id))
    model.pointerDown(at: Self.inPreview)
    #expect(model.openScreen == laptop.id)
    model.pointerMoved(to: Self.inPreview)
    scheduler.advance(by: .seconds(1))
    #expect(model.openScreen == laptop.id)
  }
}
