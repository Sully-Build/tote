import CoreGraphics
import Testing

@testable import ToteCore

/// B1: which panels may become key. Only the open shelf's screen. A closed
/// panel that could take key would get it back from AppKit when another
/// Tote panel orders out, and a paste's Cmd+V would beep in Tote.
@MainActor @Suite struct NotchKeyFocusTests {
  /// Laptop with a notch, and an external screen with the pill.
  nonisolated static let laptop = ScreenFixtures.macBookPro14
  nonisolated static let external = ScreenFixtures.external27

  /// Points on each screen's shape (see `NotchModelTests`).
  static let onLaptopNotch = CGPoint(x: 700, y: 970)
  static let onExternalPill = CGPoint(x: 2800, y: 1430)

  enum Setup: String, CaseIterable, CustomTestStringConvertible {
    case allClosed, laptopPeek, laptopOpen, laptopOpenExpanded, laptopOpenWithPreview
    case pillOpen, pillOpenFromShortcut, openThenPasted, openThenEscape
    case laptopOpenThenPillClicked

    var testDescription: String { rawValue }
  }

  /// Expected `allowsKey` for (laptop, external).
  nonisolated static let table: [(Setup, Bool, Bool)] = [
    (.allClosed, false, false),
    (.laptopPeek, false, false),
    (.laptopOpen, true, false),
    (.laptopOpenExpanded, true, false),
    (.laptopOpenWithPreview, true, false),
    (.pillOpen, false, true),
    (.pillOpenFromShortcut, false, true),
    (.openThenPasted, false, false),
    (.openThenEscape, false, false),
    (.laptopOpenThenPillClicked, false, true),
  ]

  @Test(arguments: table)
  func onlyTheOpenShelfsScreenMayTakeKey(setup: Setup, laptopKey: Bool, externalKey: Bool) {
    let scheduler = FakeScheduler()
    let model = NotchModel(scheduler: scheduler)
    model.update(screens: [Self.laptop, Self.external], settings: NotchScreenSettings())
    #expect(model.placements.map(\.geometry.style) == [.notch, .pill])

    switch setup {
    case .allClosed:
      break
    case .laptopPeek:
      model.pointerMoved(to: Self.onLaptopNotch)
      scheduler.advance(by: NotchTiming.hoverDelay)
      #expect(model.phase(on: Self.laptop.id) == .peek)
    case .laptopOpen:
      model.pointerDown(at: Self.onLaptopNotch)
    case .laptopOpenExpanded:
      model.pointerDown(at: Self.onLaptopNotch)
      model.resize(to: .expanded)
      #expect(model.size(on: Self.laptop.id) == .expanded)
    case .laptopOpenWithPreview:
      model.pointerDown(at: Self.onLaptopNotch)
      model.setPreviewShown(true, on: Self.laptop.id)
      #expect(model.isPreviewShown(on: Self.laptop.id))
    case .pillOpen:
      model.pointerDown(at: Self.onExternalPill)
    case .pillOpenFromShortcut:
      model.openFromShortcut(pointerAt: CGPoint(x: 3000, y: 300))
    case .openThenPasted:
      model.pointerDown(at: Self.onLaptopNotch)
      model.didPaste()
    case .openThenEscape:
      model.pointerDown(at: Self.onLaptopNotch)
      model.escape()
    case .laptopOpenThenPillClicked:
      model.pointerDown(at: Self.onLaptopNotch)
      model.pointerDown(at: Self.onExternalPill)
    }

    #expect(model.allowsKey(on: Self.laptop.id) == laptopKey)
    #expect(model.allowsKey(on: Self.external.id) == externalKey)
  }

  @Test func aScreenWithNoNotchNeverTakesKey() {
    let model = NotchModel(scheduler: FakeScheduler())
    model.update(screens: [Self.laptop], settings: NotchScreenSettings())
    model.pointerDown(at: Self.onLaptopNotch)
    #expect(model.allowsKey(on: Self.external.id) == false)
    #expect(model.allowsKey(on: ScreenID(404)) == false)
  }
}
