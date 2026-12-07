import Foundation
import Testing

@testable import ToteCore

/// Where macOS saves screenshots, from the `com.apple.screencapture
/// location` setting. Table test; no real file system.
@Suite struct ScreenshotLocationTests {
  static let home = URL(fileURLWithPath: "/Users/test", isDirectory: true)
  static let desktop = "/Users/test/Desktop"
  static let folders: Set<String> = [
    desktop, "/Users/test/Pictures/Screenshots", "/Volumes/Work/Shots", "/Users/test/My Shots",
  ]

  struct Row: Sendable, CustomTestStringConvertible {
    var setting: String?
    var expected: String
    var testDescription: String { "\(setting ?? "nil") -> \(expected)" }
  }

  static let rows: [Row] = [
    Row(setting: nil, expected: desktop),
    Row(setting: "", expected: desktop),
    Row(setting: "   ", expected: desktop),
    Row(setting: "~/Pictures/Screenshots", expected: "/Users/test/Pictures/Screenshots"),
    Row(setting: "~/Pictures/Screenshots/", expected: "/Users/test/Pictures/Screenshots"),
    Row(setting: "/Volumes/Work/Shots", expected: "/Volumes/Work/Shots"),
    Row(setting: "/Volumes/Work//Shots/", expected: "/Volumes/Work/Shots"),
    Row(setting: "/Users/test/My Shots", expected: "/Users/test/My Shots"),
    Row(setting: "file:///Volumes/Work/Shots/", expected: "/Volumes/Work/Shots"),
    Row(setting: "file:///Users/test/My%20Shots/", expected: "/Users/test/My Shots"),
    // A folder that no longer exists: macOS saves to the Desktop then.
    Row(setting: "/Volumes/Unplugged/Shots", expected: desktop),
    // A relative path has no defined base; the Desktop is the safe guess.
    Row(setting: "Pictures/Screenshots", expected: desktop),
    // `~user` is another user's home; not ours to watch.
    Row(setting: "~other/Shots", expected: desktop),
  ]

  @Test(arguments: rows)
  func resolvesTheFolderToWatch(_ row: Row) {
    let folder = ScreenshotLocation.resolve(
      setting: row.setting, home: Self.home,
      isDirectory: { Self.folders.contains($0.path) })

    #expect(folder.path == row.expected)
  }

  @Test func theHomeFolderCountsWhenItIsAFolder() {
    let folder = ScreenshotLocation.resolve(
      setting: "~", home: Self.home, isDirectory: { _ in true })
    #expect(folder.path == "/Users/test")
  }
}
