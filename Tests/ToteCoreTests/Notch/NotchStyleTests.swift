import Testing

@testable import ToteCore

@Suite struct NotchStyleTests {
  static let cases: [(ScreenInfo, ScreenMode?, NotchStyle?)] = [
    // A notch screen follows the setting; no setting means notch.
    (ScreenFixtures.macBookPro14, nil, .notch),
    (ScreenFixtures.macBookPro14, .notch, .notch),
    (ScreenFixtures.macBookPro14, .pill, .pill),
    (ScreenFixtures.macBookPro14, .off, nil),
    // A screen without a notch cannot draw one, so "notch" falls back to
    // the pill (DESIGN.md section 3: "External screens ... show a pill").
    (ScreenFixtures.external27, nil, .pill),
    (ScreenFixtures.external27, .notch, .pill),
    (ScreenFixtures.external27, .pill, .pill),
    (ScreenFixtures.external27, .off, nil),
  ]

  @Test(arguments: cases)
  func styleFollowsTheScreenAndItsSetting(
    screen: ScreenInfo, mode: ScreenMode?, expected: NotchStyle?
  ) {
    #expect(NotchStyle.resolve(for: screen, mode: mode) == expected)
  }
}
