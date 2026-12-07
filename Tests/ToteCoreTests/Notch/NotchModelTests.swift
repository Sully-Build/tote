import CoreGraphics
import Testing

@testable import ToteCore

private let laptop = ScreenFixtures.macBookPro14
private let external = ScreenFixtures.external27

/// Laptop notch body: x 664..848, y 950..982. External pill: x 2712..2872,
/// y 1418..1438. External screen spans x 1512..4072.
private enum At {
  static let onLaptopNotch = CGPoint(x: 700, y: 970)
  static let onExternalPill = CGPoint(x: 2800, y: 1430)
  static let laptopDesktop = CGPoint(x: 100, y: 100)
  static let externalDesktop = CGPoint(x: 3000, y: 300)
}

@MainActor @Suite struct NotchModelTests {
  let scheduler = FakeScheduler()
  let model: NotchModel

  init() {
    model = NotchModel(scheduler: scheduler)
    model.update(screens: [laptop, external], settings: NotchScreenSettings())
  }

  @Test func everyPlacedScreenStartsClosed() {
    #expect(model.placements.map(\.screen.id) == [laptop.id, external.id])
    #expect(model.phase(on: laptop.id) == .closed)
    #expect(model.phase(on: external.id) == .closed)
    #expect(model.openScreen == nil)
  }

  @Test func hoverPeeksOnlyAfterTheFullDelay() {
    model.pointerMoved(to: At.onLaptopNotch)
    #expect(model.acceptsMouse(on: laptop.id))
    scheduler.advance(by: .milliseconds(299))
    #expect(model.phase(on: laptop.id) == .closed)
    scheduler.advance(by: .milliseconds(1))
    #expect(model.phase(on: laptop.id) == .peek)
    #expect(model.phase(on: external.id) == .closed)
  }

  @Test func aCancelledHoverNeverFires() {
    model.pointerMoved(to: At.onLaptopNotch)
    model.pointerMoved(to: At.laptopDesktop)
    #expect(scheduler.pendingCount == 0)
    scheduler.advance(by: .seconds(1))
    #expect(model.phase(on: laptop.id) == .closed)
  }

  @Test func leavingTheOpenShelfClosesItAfterTheLeaveDelay() {
    model.pointerMoved(to: At.onLaptopNotch)
    model.pointerDown(at: At.onLaptopNotch)
    #expect(model.openScreen == laptop.id)
    model.pointerMoved(to: At.laptopDesktop)
    scheduler.advance(by: .milliseconds(399))
    #expect(model.phase(on: laptop.id) == .open)
    scheduler.advance(by: .milliseconds(1))
    #expect(model.phase(on: laptop.id) == .closed)
    #expect(model.openScreen == nil)
  }

  @Test func theShortcutOpensTheScreenUnderThePointer() {
    model.openFromShortcut(pointerAt: At.externalDesktop)
    #expect(model.openScreen == external.id)
    #expect(model.phase(on: laptop.id) == .closed)
  }

  @Test func onlyOneScreenIsOpenAtATime() {
    model.openFromShortcut(pointerAt: At.externalDesktop)
    model.openFromShortcut(pointerAt: At.laptopDesktop)
    #expect(model.phase(on: laptop.id) == .open)
    #expect(model.phase(on: external.id) == .closed)
  }

  @Test func clickingTheOtherNotchMovesTheShelfThere() {
    model.openFromShortcut(pointerAt: At.externalDesktop)
    model.pointerMoved(to: At.onLaptopNotch)
    model.pointerDown(at: At.onLaptopNotch)
    #expect(model.openScreen == laptop.id)
    #expect(model.phase(on: external.id) == .closed)
  }

  @Test func theShortcutFallsBackToTheFirstScreenWhenThePointersScreenIsOff() {
    model.update(
      screens: [laptop, external], settings: NotchScreenSettings(modes: [external.key: .off]))
    model.openFromShortcut(pointerAt: At.externalDesktop)
    #expect(model.openScreen == laptop.id)
  }

  @Test func theShortcutDoesNothingWhenEveryScreenIsOff() {
    model.update(
      screens: [laptop, external],
      settings: NotchScreenSettings(modes: [laptop.key: .off, external.key: .off]))
    model.openFromShortcut(pointerAt: At.laptopDesktop)
    #expect(model.openScreen == nil)
    #expect(model.placements.isEmpty)
  }

  @Test func escAndPasteCloseTheShelf() {
    model.openFromShortcut(pointerAt: At.laptopDesktop)
    model.escape()
    #expect(model.openScreen == nil)
    model.openFromShortcut(pointerAt: At.laptopDesktop)
    model.didPaste()
    #expect(model.openScreen == nil)
  }

  @Test func aScreenChangeClosesEverythingAndDropsPendingTimers() {
    model.pointerMoved(to: At.onExternalPill)
    model.openFromShortcut(pointerAt: At.laptopDesktop)
    model.update(screens: [laptop], settings: NotchScreenSettings())
    #expect(model.placements.map(\.screen.id) == [laptop.id])
    #expect(model.phase(on: laptop.id) == .closed)
    #expect(scheduler.pendingCount == 0)
    scheduler.advance(by: .seconds(1))
    #expect(model.phase(on: external.id) == .closed)
  }

  @Test func unknownScreensReadAsClosed() {
    #expect(model.phase(on: ScreenID(404)) == .closed)
    #expect(model.acceptsMouse(on: ScreenID(404)) == false)
  }
}
