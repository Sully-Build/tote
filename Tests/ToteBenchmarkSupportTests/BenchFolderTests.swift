import Foundation
import Testing
import ToteBenchmarkSupport

/// R14 review: the memory benchmark writes into and deletes the folder it
/// is given, and a person can give it any path by hand. These rules keep
/// their own files safe. Temp folders only; each case removes its own.
struct BenchFolderTests {
  /// The folder as the case finds it.
  enum Start: Sendable, CustomTestStringConvertible {
    case missing, empty, othersFiles, seeded

    var testDescription: String {
      switch self {
      case .missing: "no folder"
      case .empty: "an empty folder"
      case .othersFiles: "a folder with someone's files"
      case .seeded: "a folder seed made"
      }
    }
  }

  enum Step: Sendable {
    case seed, measure, clean
  }

  @Test(
    arguments: [
      // (folder, step, refused, folder still there, someone's files kept)
      (Start.missing, Step.seed, nil, true, false),
      (.empty, .seed, nil, true, false),
      (.othersFiles, .seed, BenchFolder.Refusal.notEmpty, true, true),
      (.othersFiles, .clean, .noMarker, true, true),
      (.empty, .clean, .noMarker, true, false),
      (.seeded, .clean, nil, false, false),
      (.othersFiles, .measure, .noMarker, true, true),
      (.empty, .measure, .noMarker, true, false),
      (.seeded, .measure, nil, true, false),
    ] as [(Start, Step, BenchFolder.Refusal?, Bool, Bool)])
  func onlyAFolderTheToolMadeIsWrittenOrRemoved(
    start: Start, step: Step, refusal: BenchFolder.Refusal?, stays: Bool, keepsFiles: Bool
  ) throws {
    let parent = FileManager.default.temporaryDirectory.appendingPathComponent(
      "tote-bench-folder-tests-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: parent) }
    let folder = BenchFolder(root: parent.appendingPathComponent("bench", isDirectory: true))
    let ownFile = folder.root.appendingPathComponent("thesis.txt")

    switch start {
    case .missing:
      break
    case .empty:
      try FileManager.default.createDirectory(at: folder.root, withIntermediateDirectories: true)
    case .othersFiles:
      try FileManager.default.createDirectory(at: folder.root, withIntermediateDirectories: true)
      try Data("mine".utf8).write(to: ownFile)
    case .seeded:
      try folder.prepareForSeed()
    }
    let markerBefore = FileManager.default.fileExists(atPath: folder.marker.path)

    var refused: BenchFolder.Refusal?
    do {
      switch step {
      case .seed: try folder.prepareForSeed()
      case .measure: try folder.requireMarker()
      case .clean: try folder.remove()
      }
    } catch let error as BenchFolder.Refusal {
      refused = error
    }

    #expect(refused == refusal)
    #expect(FileManager.default.fileExists(atPath: folder.root.path) == stays)
    #expect(FileManager.default.fileExists(atPath: ownFile.path) == keepsFiles)
    if refusal != nil {
      // A refusal writes nothing: no marker appears, no folder is made.
      #expect(FileManager.default.fileExists(atPath: folder.marker.path) == markerBefore)
      #expect(!FileManager.default.fileExists(atPath: folder.files.path) || start == .seeded)
    } else if step == .seed {
      #expect(FileManager.default.fileExists(atPath: folder.marker.path))
    }
  }
}
