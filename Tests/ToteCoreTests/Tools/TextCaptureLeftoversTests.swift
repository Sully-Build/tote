import Foundation
import Testing

@testable import ToteCore

/// Text capture writes the selected area (screen content) to a temp folder
/// and deletes it at once. A helper that exits mid-capture (the host quit,
/// a crash, SIGKILL) cannot; the next launch removes what is left
/// (review round 1). Runs on a new temp folder, never the real `$TMPDIR`.
@Suite struct TextCaptureLeftoversTests {
  static let now = Date(timeIntervalSince1970: 1_800_000_000)

  func folder(_ root: URL, _ name: String, age: TimeInterval) throws -> URL {
    let url = root.appendingPathComponent(name, isDirectory: true)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    try Data([0x89, 0x50]).write(to: url.appendingPathComponent("area.png"))
    try FileManager.default.setAttributes(
      [.modificationDate: Self.now.addingTimeInterval(-age)], ofItemAtPath: url.path)
    return url
  }

  func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }

  @Test func removesOnlyOldTextCaptureFolders() throws {
    let root = try StoreFixtures.temporaryFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let old = try folder(root, "tote-text-capture-OLD", age: 3600)
    let justOld = try folder(
      root, "tote-text-capture-EDGE", age: TextCaptureLeftovers.minimumAge + 1)
    // Another helper (a second host app) may be capturing right now.
    let fresh = try folder(root, "tote-text-capture-NEW", age: 5)
    let other = try folder(root, "tote-store-tests-KEEP", age: 3600)
    let lookalike = root.appendingPathComponent("tote-text-capture-file")
    try Data([1]).write(to: lookalike)
    try FileManager.default.setAttributes(
      [.modificationDate: Self.now.addingTimeInterval(-3600)], ofItemAtPath: lookalike.path)

    let removed = TextCaptureLeftovers.remove(in: root, now: Self.now)

    #expect(removed == 2)
    #expect(!exists(old))
    #expect(!exists(justOld))
    #expect(exists(fresh))
    #expect(exists(other))
    #expect(exists(lookalike))
  }

  @Test func aMissingFolderRemovesNothing() throws {
    let root = try StoreFixtures.temporaryFolder()
    try FileManager.default.removeItem(at: root)
    #expect(TextCaptureLeftovers.remove(in: root, now: Self.now) == 0)
  }

  /// The real capture names its folders with the same prefix the sweep
  /// looks for.
  @MainActor @Test func theRealCaptureUsesTheSweptPrefix() {
    #expect(SystemScreenAreaCapture.folderPrefix == TextCaptureLeftovers.prefix)
  }
}
