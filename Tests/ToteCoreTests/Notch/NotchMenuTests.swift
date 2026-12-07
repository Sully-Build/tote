import CoreGraphics
import Testing

@testable import ToteCore

/// The card menu's panels (item R4a) are part of the open notch, like the
/// preview (S11): moving onto them is not leaving, and a click in them is
/// not a click outside. The menu may hang past the shelf's shape.
@MainActor @Suite struct NotchMenuTests {
  static let inShelf = CGPoint(x: 500, y: 800)
  /// Under the 14-inch shelf (bottom 682), where no preview shows.
  static let menuFrame = CGRect(x: 450, y: 450, width: 200, height: 260)
  static let inMenuBelowTheShelf = CGPoint(x: 500, y: 500)

  func openInteraction(menu: [CGRect]) -> NotchInteraction {
    var notch = NotchInteraction(geometry: .make(for: ScreenFixtures.macBookPro14, style: .notch))
    _ = notch.handle(.openRequested)
    _ = notch.handle(.pointerMoved(Self.inShelf))
    _ = notch.handle(.menuChanged(frames: menu))
    return notch
  }

  @Test func movingOntoTheMenuIsNotLeaving() {
    var notch = openInteraction(menu: [Self.menuFrame])
    #expect(notch.handle(.pointerMoved(Self.inMenuBelowTheShelf)) == [])
    #expect(notch.pointerInside)
  }

  @Test func aClickInTheMenuKeepsTheShelfOpen() {
    var notch = openInteraction(menu: [Self.menuFrame])
    #expect(notch.handle(.pointerDown(Self.inMenuBelowTheShelf)) == [])
    #expect(notch.phase == .open)
  }

  @Test func withTheMenuClosedItsPlaceIsOutside() {
    var notch = openInteraction(menu: [Self.menuFrame])
    _ = notch.handle(.menuChanged(frames: []))
    #expect(
      notch.handle(.pointerMoved(Self.inMenuBelowTheShelf))
        == [.start(.leave, after: NotchTiming.leaveDelay)])
    _ = notch.handle(.pointerDown(Self.inMenuBelowTheShelf))
    #expect(notch.phase == .closed)
  }

  /// A closed notch forgets the menu: its place never opens or keeps it.
  @Test func theMenuDoesNotCountOnceTheNotchCloses() {
    var notch = openInteraction(menu: [Self.menuFrame])
    _ = notch.handle(.escape)
    _ = notch.handle(.pointerDown(Self.inMenuBelowTheShelf))
    #expect(notch.phase == .closed)
    _ = notch.handle(.openRequested)
    _ = notch.handle(.pointerDown(Self.inMenuBelowTheShelf))
    #expect(notch.phase == .closed)
  }

  @Test func theModelSetsTheMenuOnTheOpenScreen() {
    let scheduler = FakeScheduler()
    let model = NotchModel(scheduler: scheduler)
    let laptop = ScreenFixtures.macBookPro14
    model.update(screens: [laptop, ScreenFixtures.external27], settings: NotchScreenSettings())
    model.openFromShortcut(pointerAt: Self.inShelf)
    model.setMenuFrames([Self.menuFrame])
    model.pointerMoved(to: Self.inMenuBelowTheShelf)
    scheduler.advance(by: .seconds(1))
    model.pointerDown(at: Self.inMenuBelowTheShelf)
    #expect(model.openScreen == laptop.id)
    model.setMenuFrames([])
    model.pointerDown(at: Self.inMenuBelowTheShelf)
    #expect(model.openScreen == nil)
  }
}
