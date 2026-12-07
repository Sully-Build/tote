import AppKit
import Foundation
import SnapshotTesting
import Testing

/// ENV-7: snapshot references are kept per macOS major version.
///
/// Text and controls render a little differently on each macOS major
/// version, so one shared set of images fails on every version but the one
/// it was recorded on (CI on macOS 26 failed 123 snapshots recorded on
/// macOS 27). Each version gets its own folder,
/// `__Snapshots__/macOS-<major>/<TestFile>/`, with the same strict match.
///
/// Recording is off unless `TOTE_RECORD_SNAPSHOTS=1` is set. Without it a
/// missing reference fails and writes nothing, so CI can never pass by
/// recording its own references. The library's own `SNAPSHOT_TESTING_RECORD`
/// is ignored: the mode is always passed in explicitly.
enum SnapshotReferences {
  static let recordVariable = "TOTE_RECORD_SNAPSHOTS"
  /// The GitHub workflow that records the set for CI's macOS.
  static let recordWorkflow = "Record snapshots"

  // One strictness for every snapshot. Changing it is a product decision
  // (a looser match hides real layout changes), not a way to pass CI.

  /// Share of pixels that must match: all of them.
  static let precision: Float = 1
  /// How close each pixel must be (perceptually); 0.98 absorbs only
  /// antialiasing noise. `theMatchStrictnessIsPinned` guards both values.
  static let perceptualPrecision: Float = 0.98

  static var strategy: Snapshotting<NSImage, NSImage> {
    .image(precision: precision, perceptualPrecision: perceptualPrecision)
  }

  static var runningOSMajor: Int { ProcessInfo.processInfo.operatingSystemVersion.majorVersion }

  static func folder(osMajor: Int) -> String { "macOS-\(osMajor)" }

  /// `<test file's folder>/__Snapshots__/macOS-<major>/<test file name>`.
  static func directory(testFile: String, osMajor: Int) -> URL {
    let file = URL(fileURLWithPath: testFile, isDirectory: false)
    return file.deletingLastPathComponent()
      .appendingPathComponent("__Snapshots__")
      .appendingPathComponent(folder(osMajor: osMajor))
      .appendingPathComponent(file.deletingPathExtension().lastPathComponent)
  }

  /// The library's file name for a named snapshot: `<test>.<name>.png`,
  /// with each part cleaned the way the library cleans it.
  static func fileName(testName: String, name: String) -> String {
    "\(pathComponent(testName)).\(pathComponent(name)).png"
  }

  /// Only the exact value `1` records, so a stray or misspelt value in CI
  /// cannot turn recording on.
  static func isRecording(_ environment: [String: String]) -> Bool {
    environment[recordVariable] == "1"
  }

  /// Compares `image` with its reference in `directory`. Returns nil on a
  /// match, else the failure message. Records (writes missing references
  /// only, and still fails) only when `environment` asks for it.
  static func failure(
    of image: NSImage, named name: String, testName: String, in directory: URL,
    osMajor: Int, environment: [String: String],
    fileID: StaticString = #fileID, filePath: StaticString = #filePath,
    line: UInt = #line, column: UInt = #column
  ) -> String? {
    let recording = isRecording(environment)
    let reference = directory.appendingPathComponent(fileName(testName: testName, name: name))
    if !recording && !FileManager.default.fileExists(atPath: reference.path) {
      return missingMessage(reference: reference, osMajor: osMajor)
    }
    return verifySnapshot(
      of: image, as: strategy, named: name, record: recording ? .missing : .never,
      snapshotDirectory: directory.path, fileID: fileID, file: filePath,
      testName: testName, line: line, column: column)
  }

  static func missingMessage(reference: URL, osMajor: Int) -> String {
    let set = folder(osMajor: osMajor)
    return """
      No \(set) snapshot reference: \(reference.path)
      References are kept per macOS major version (AGENTS.md, testing rules). \
      To record the missing \(set) references, run \
      `\(recordVariable)=1 swift test --filter ToteUITests` on macOS \(osMajor), \
      or run the "\(recordWorkflow)" GitHub workflow and unzip its artifact \
      snapshots-\(set) into Tests/ToteUITests/__Snapshots__/\(set)/. \
      Check the new images before you commit them.
      """
  }

  /// Same rule as swift-snapshot-testing's `sanitizePathComponent`
  /// (internal there): runs of non-word characters become one "-", and a
  /// leading or trailing "-" is dropped.
  private static func pathComponent(_ string: String) -> String {
    string
      .replacingOccurrences(of: "\\W+", with: "-", options: .regularExpression)
      .replacingOccurrences(of: "^-|-$", with: "", options: .regularExpression)
  }
}

/// Asserts `image` matches its reference for the running macOS. Use this,
/// never `assertSnapshot`, so every test reads the right OS folder with the
/// same strictness and never records unless asked.
func assertToteSnapshot(
  of image: NSImage, named name: String, testName: String = #function,
  fileID: StaticString = #fileID, filePath: StaticString = #filePath,
  line: UInt = #line, column: UInt = #column
) {
  let osMajor = SnapshotReferences.runningOSMajor
  let message = SnapshotReferences.failure(
    of: image, named: name, testName: testName,
    in: SnapshotReferences.directory(testFile: "\(filePath)", osMajor: osMajor),
    osMajor: osMajor, environment: ProcessInfo.processInfo.environment,
    fileID: fileID, filePath: filePath, line: line, column: column)
  guard let message else { return }
  Issue.record(
    Comment(rawValue: message),
    sourceLocation: SourceLocation(
      fileID: "\(fileID)", filePath: "\(filePath)", line: Int(line), column: Int(column)))
}
