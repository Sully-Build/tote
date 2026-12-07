import AppKit
import Foundation
import Testing

@testable import ToteCore

/// The seam R2b uses: `SystemPasteboard` over a drag's pasteboard is a
/// `DropSource`. Tested on a private pasteboard with a unique name, written
/// the way AppKit writes a drag of two files. That pasteboard is not the
/// clipboard: no test here reads or writes `NSPasteboard.general`.
@MainActor @Suite struct SystemDropSourceTests {
  @Test func aDragOfTwoFilesOnARealPasteboardIsOneFileClipOfTwoLinks() throws {
    let raw = NSPasteboard(name: .init("build.sully.tote.tests.\(UUID().uuidString)"))
    defer { raw.releaseGlobally() }
    // `isDirectory:` given, so making the URLs does not ask the file system.
    let urls = [
      NSURL(fileURLWithPath: "/Users/test/a.pdf", isDirectory: false),
      NSURL(fileURLWithPath: "/Users/test/My Notes.txt", isDirectory: false),
    ]
    raw.clearContents()
    raw.writeObjects(urls)
    let rig = try DropRig()
    rig.applySettings()

    let outcome = rig.drop(SystemPasteboard(raw), from: nil)

    let clip = try #require(try rig.clips().first)
    #expect(outcome == .stored(clip.id))
    #expect(clip.kind == .file)
    #expect(try rig.types(of: clip) == [[.fileURL], [.fileURL]])
    #expect(
      try rig.data(of: clip, type: .fileURL) == [
        Data(utf8: "file:///Users/test/a.pdf"), Data(utf8: "file:///Users/test/My%20Notes.txt"),
      ])
  }
}
