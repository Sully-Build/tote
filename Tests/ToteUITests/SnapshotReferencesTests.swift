import AppKit
import Foundation
import Testing

/// ENV-7: the rules for where snapshot references live and when they may be
/// written. Text renders a little differently on each macOS major version,
/// so one shared set fails on every other version (CI on macOS 26 failed
/// 123 snapshots recorded on macOS 27). A wrong rule here either compares
/// against another version's images or lets CI write references silently.
@MainActor @Suite struct SnapshotReferencesTests {
  @Test(arguments: [
    (14, "macOS-14"),
    (26, "macOS-26"),
    (27, "macOS-27"),
  ])
  func theFolderIsNamedForTheMajorVersion(osMajor: Int, folder: String) {
    #expect(SnapshotReferences.folder(osMajor: osMajor) == folder)
  }

  @Test(arguments: [
    (
      "/repo/Tests/ToteUITests/ShelfCardSnapshotTests.swift", 27,
      "/repo/Tests/ToteUITests/__Snapshots__/macOS-27/ShelfCardSnapshotTests"
    ),
    (
      "/repo/Tests/ToteUITests/ShelfCardSnapshotTests.swift", 26,
      "/repo/Tests/ToteUITests/__Snapshots__/macOS-26/ShelfCardSnapshotTests"
    ),
    (
      "/a/b/NotchViewSnapshotTests.swift", 26,
      "/a/b/__Snapshots__/macOS-26/NotchViewSnapshotTests"
    ),
  ])
  func theDirectoryIsTheTestFilesFolderForThatVersion(
    testFile: String, osMajor: Int, directory: String
  ) {
    #expect(
      SnapshotReferences.directory(testFile: testFile, osMajor: osMajor).path == directory)
  }

  /// Matches swift-snapshot-testing's own naming, so the moved references
  /// are found under their old file names.
  @Test(arguments: [
    ("states()", "notch-closed", "states.notch-closed.png"),
    ("cards", "color-hover", "cards.color-hover.png"),
    ("theTypesChipLit()", "chips types", "theTypesChipLit.chips-types.png"),
  ])
  func theFileNameFollowsTheLibrary(testName: String, name: String, file: String) {
    #expect(SnapshotReferences.fileName(testName: testName, name: name) == file)
  }

  /// Only `TOTE_RECORD_SNAPSHOTS=1` records. The library's own
  /// `SNAPSHOT_TESTING_RECORD` must not: the gate and CI never record.
  @Test(
    arguments: [
      ([:], false),
      (["TOTE_RECORD_SNAPSHOTS": "1"], true),
      (["TOTE_RECORD_SNAPSHOTS": "0"], false),
      (["TOTE_RECORD_SNAPSHOTS": ""], false),
      (["TOTE_RECORD_SNAPSHOTS": "yes"], false),
      (["SNAPSHOT_TESTING_RECORD": "all"], false),
      (["SNAPSHOT_TESTING_RECORD": "missing"], false),
    ] as [([String: String], Bool)])
  func recordingNeedsTheExplicitVariable(environment: [String: String], recording: Bool) {
    #expect(SnapshotReferences.isRecording(environment) == recording)
  }

  // MARK: the check itself, in a temp folder

  /// A missing reference fails with a message that names the OS folder and
  /// how to record it, and writes nothing.
  @Test func aMissingReferenceFailsAndWritesNothing() throws {
    let folder = try TempFolder()
    let directory = folder.url.appendingPathComponent("macOS-26/FakeTests")
    let message = SnapshotReferences.failure(
      of: Self.image, named: "dot", testName: "draws()", in: directory, osMajor: 26,
      environment: [:])
    let text = try #require(message)
    #expect(text.contains("macOS-26"))
    #expect(text.contains("TOTE_RECORD_SNAPSHOTS=1"))
    #expect(text.contains("swift test --filter ToteUITests"))
    #expect(!text.contains("GitHub"))
    #expect(!FileManager.default.fileExists(atPath: directory.path))
  }

  /// The library's own variable does not record either.
  @Test func theLibraryVariableDoesNotRecord() throws {
    let folder = try TempFolder()
    let directory = folder.url.appendingPathComponent("macOS-26/FakeTests")
    let message = SnapshotReferences.failure(
      of: Self.image, named: "dot", testName: "draws()", in: directory, osMajor: 26,
      environment: ["SNAPSHOT_TESTING_RECORD": "all"])
    #expect(message != nil)
    #expect(
      !FileManager.default.fileExists(
        atPath: directory.appendingPathComponent("draws.dot.png").path))
  }

  /// With the variable the reference is written and the test still fails,
  /// so a recording run is never green; the next normal run matches it.
  @Test func recordingWritesTheReferenceThenItMatches() throws {
    let folder = try TempFolder()
    let directory = folder.url.appendingPathComponent("macOS-26/FakeTests")
    let recorded = SnapshotReferences.failure(
      of: Self.image, named: "dot", testName: "draws()", in: directory, osMajor: 26,
      environment: ["TOTE_RECORD_SNAPSHOTS": "1"])
    #expect(recorded != nil)
    #expect(
      FileManager.default.fileExists(
        atPath: directory.appendingPathComponent("draws.dot.png").path))
    let checked = SnapshotReferences.failure(
      of: Self.image, named: "dot", testName: "draws()", in: directory, osMajor: 26,
      environment: [:])
    #expect(checked == nil)
  }

  /// Recording adds missing references only. An existing reference that
  /// differs fails and stays byte for byte, so a recording run never replaces a
  /// committed image by accident.
  @Test func recordingKeepsADifferentExistingReference() throws {
    let folder = try TempFolder()
    let directory = folder.url.appendingPathComponent("macOS-26/FakeTests")
    let reference = directory.appendingPathComponent("draws.dot.png")
    _ = SnapshotReferences.failure(
      of: Self.image, named: "dot", testName: "draws()", in: directory, osMajor: 26,
      environment: ["TOTE_RECORD_SNAPSHOTS": "1"])
    let before = try Data(contentsOf: reference)
    let message = SnapshotReferences.failure(
      of: Self.otherImage, named: "dot", testName: "draws()", in: directory, osMajor: 26,
      environment: ["TOTE_RECORD_SNAPSHOTS": "1"])
    #expect(message != nil)
    #expect(try Data(contentsOf: reference) == before)
  }

  /// The match strictness is pinned: a looser match would hide real layout
  /// changes, so changing it must show up as a failing test, not only in
  /// review.
  @Test func theMatchStrictnessIsPinned() {
    #expect(SnapshotReferences.precision == 1)
    #expect(SnapshotReferences.perceptualPrecision == 0.98)
  }

  /// Every reference sits in a `macOS-<major>` folder, so none is left in
  /// the old shared layout where every OS would compare against it.
  @Test func everyReferenceIsInAnOSFolder() throws {
    let root = URL(fileURLWithPath: "\(#filePath)").deletingLastPathComponent()
      .appendingPathComponent("__Snapshots__")
    let entries = try FileManager.default.contentsOfDirectory(atPath: root.path)
      .filter { !$0.hasPrefix(".") }
    #expect(!entries.isEmpty)
    for entry in entries {
      #expect(entry.wholeMatch(of: /macOS-[0-9]+/) != nil, "\(entry) is not an OS folder")
    }
  }

  static var image: NSImage { filled(.systemOrange) }
  static var otherImage: NSImage { filled(.systemBlue) }

  static func filled(_ color: NSColor) -> NSImage {
    NSImage(size: CGSize(width: 4, height: 4), flipped: false) { rect in
      color.setFill()
      rect.fill()
      return true
    }
  }
}

/// A fresh folder in the temp directory, removed when the test ends.
private final class TempFolder {
  let url: URL

  init() throws {
    url = FileManager.default.temporaryDirectory
      .appendingPathComponent("ToteSnapshotReferences-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
  }

  deinit { try? FileManager.default.removeItem(at: url) }
}
