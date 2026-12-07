import Foundation
import Testing

@testable import ToteCore

/// Exports of a deleted clip (R6): the copy of its image a host action
/// wrote is Tote's own data for the clip, so it goes with the clip.
@Suite struct HostClipExporterDeleteTests {
  typealias FakeExportFolder = HostClipExporterTests.FakeExportFolder

  let store: ClipStore
  let folder = FakeExportFolder()
  let exporter: HostClipExporter

  init() throws {
    store = try StoreFixtures.inMemoryStore()
    exporter = HostClipExporter(store: store, folder: folder)
  }

  @Test(arguments: [
    ("clip-7.png", 7 as Clip.ID?), ("clip-7.tiff", 7), ("clip-12.jpg", 12), ("clip-7", nil),
    ("clip-.png", nil), ("clip-x.png", nil), ("notes.png", nil), ("clip-7.png.tmp", nil),
    ("Xclip-7.png", nil),
  ])
  func theClipOfAnExportIsReadFromItsName(name: String, id: Clip.ID?) {
    #expect(HostClipExporter.clipID(ofExportNamed: name) == id)
  }

  @Test func removingTheExportsOfAClipLeavesOtherClipsExports() throws {
    _ = try folder.write(Data([1]), named: "clip-7.png")
    _ = try folder.write(Data([2]), named: "clip-7.heic")
    _ = try folder.write(Data([3]), named: "clip-77.png")
    _ = try folder.write(Data([4]), named: "clip-8.png")

    exporter.removeExports(of: 7)

    #expect(Set(folder.files.keys) == ["clip-77.png", "clip-8.png"])
  }

  /// A delete whose undo window never ended (the helper crashed) leaves
  /// its export behind; the next launch removes it.
  @Test func atLaunchExportsOfClipsNoLongerStoredGo() throws {
    let kept = try store.insert(StoreFixtures.text("kept")).clip.id
    _ = try folder.write(Data([1]), named: "clip-\(kept).png")
    _ = try folder.write(Data([2]), named: "clip-\(kept + 100).png")
    _ = try folder.write(Data([3]), named: "readme.txt")

    exporter.removeExportsOfDeletedClips()

    #expect(Set(folder.files.keys) == ["clip-\(kept).png", "readme.txt"])
  }
}
