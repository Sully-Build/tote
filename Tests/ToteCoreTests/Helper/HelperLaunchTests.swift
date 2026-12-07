import Testing

@testable import ToteCore

@Suite struct HelperLaunchTests {
  static let rows: [([String], Result<HelperLaunch, HelperLaunch.ArgumentError>)] = [
    (["--data-dir", "/tmp/tote"], .success(.run(dataDir: "/tmp/tote", headless: false))),
    (
      ["--data-dir", "/tmp/tote", "--headless"],
      .success(.run(dataDir: "/tmp/tote", headless: true))
    ),
    (
      ["--headless", "--data-dir", "/tmp/tote"],
      .success(.run(dataDir: "/tmp/tote", headless: true))
    ),
    (["--notch-demo"], .success(.notchDemo)),
    // Started with nothing (for example opened from Finder): refuse at once
    // instead of waiting on a stdin no host writes to.
    ([], .failure(.missingDataDir)),
    (["--headless"], .failure(.missingDataDir)),
    (["--data-dir"], .failure(.missingValue("--data-dir"))),
    (["--data-dir", "tote"], .failure(.relativeDataDir)),
    (["--data-dir", "/tmp/tote", "--verbose"], .failure(.unknownArgument("--verbose"))),
  ]

  @Test(arguments: rows)
  func parse(arguments: [String], expected: Result<HelperLaunch, HelperLaunch.ArgumentError>) {
    #expect(
      Result { () throws(HelperLaunch.ArgumentError) in try HelperLaunch.parse(arguments) }
        == expected)
  }

  @Test func errorsSayWhatToDo() {
    #expect(
      HelperLaunch.ArgumentError.missingDataDir.description
        == "missing --data-dir <absolute path>; ToteHelper is started by its host app")
  }
}

@Suite struct NotchScreenSettingsFromProtocolTests {
  @Test func screensBecomeModesByDisplayUUID() {
    let screens = [
      ToteProtocol.ScreenSetting(screenId: "UUID-A", mode: .notch),
      ToteProtocol.ScreenSetting(screenId: "UUID-B", mode: .pill),
      ToteProtocol.ScreenSetting(screenId: "UUID-C", mode: .off),
    ]
    #expect(
      NotchScreenSettings(screens: screens)
        == NotchScreenSettings(modes: ["UUID-A": .notch, "UUID-B": .pill, "UUID-C": .off]))
  }

  @Test func noScreensMeansEveryScreenOnItsDefault() {
    #expect(NotchScreenSettings(screens: []) == NotchScreenSettings())
  }

  @Test func theLastEntryForAScreenWins() {
    let screens = [
      ToteProtocol.ScreenSetting(screenId: "UUID-A", mode: .off),
      ToteProtocol.ScreenSetting(screenId: "UUID-A", mode: .pill),
    ]
    #expect(NotchScreenSettings(screens: screens) == NotchScreenSettings(modes: ["UUID-A": .pill]))
  }
}
