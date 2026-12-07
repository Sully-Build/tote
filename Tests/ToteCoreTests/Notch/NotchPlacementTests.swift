import CoreGraphics
import Testing

@testable import ToteCore

@Suite struct NotchPlacementTests {
  let screens = [ScreenFixtures.macBookPro14, ScreenFixtures.external27]

  @Test func twoScreensByDefaultGetANotchAndAPill() {
    let placements = NotchPlacement.all(for: screens, settings: NotchScreenSettings())
    #expect(placements.map(\.screen.id) == [ScreenID(1), ScreenID(2)])
    #expect(placements.map(\.geometry.style) == [.notch, .pill])
    // Each shape sits on its own screen.
    #expect(
      placements[0].geometry.outline(for: .closed).body
        == CGRect(x: 664, y: 950, width: 184, height: 32))
    #expect(
      placements[1].geometry.outline(for: .closed).body
        == CGRect(x: 2712, y: 1418, width: 160, height: 20))
  }

  @Test func aScreenSetToOffGetsNoWindow() {
    let settings = NotchScreenSettings(modes: ["EXTERNAL-27": .off])
    let placements = NotchPlacement.all(for: screens, settings: settings)
    #expect(placements.map(\.screen.id) == [ScreenID(1)])
  }

  @Test func settingsFollowTheStableKeyNotTheDisplayID() {
    var reconnected = ScreenFixtures.external27
    reconnected.id = ScreenID(77)
    let settings = NotchScreenSettings(modes: ["EXTERNAL-27": .off])
    #expect(NotchPlacement.all(for: [reconnected], settings: settings).isEmpty)
  }

  @Test func noScreensGiveNoPlacements() {
    #expect(NotchPlacement.all(for: [], settings: NotchScreenSettings()).isEmpty)
  }
}
