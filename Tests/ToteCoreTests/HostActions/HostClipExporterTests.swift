import Foundation
import Testing
import os

@testable import ToteCore

/// The clip a host action sends (BUILD_PLAN S16): kind, cut text, source
/// app, and paths, never bytes (AGENTS.md rule 4). Images are written as a
/// file with the right extension; files go as the paths that were copied.
@Suite struct HostClipExporterTests {
  typealias P = ToteProtocol

  /// An export folder in memory that records what was written and swept.
  final class FakeExportFolder: ExportFolder {
    private let state = OSAllocatedUnfairLock<(files: [String: Data], sweeps: [Date])>(
      initialState: ([:], []))
    var files: [String: Data] { state.withLock { $0.files } }
    var sweeps: [Date] { state.withLock { $0.sweeps } }

    func write(_ data: Data, named name: String) throws -> URL {
      state.withLock { $0.files[name] = data }
      return URL(fileURLWithPath: "/exports").appendingPathComponent(name)
    }

    func removeFiles(olderThan date: Date) throws {
      state.withLock { $0.sweeps.append(date) }
    }

    func removeFiles(where shouldRemove: (String) -> Bool) throws {
      let names = state.withLock { Array($0.files.keys) }
      let gone = names.filter(shouldRemove)
      state.withLock { state in for name in gone { state.files[name] = nil } }
    }
  }

  let clock = ManualClock()
  let blobs = FakeBlobStore()
  let store: ClipStore
  let folder = FakeExportFolder()
  let exporter: HostClipExporter

  init() throws {
    store = try StoreFixtures.inMemoryStore(clock: clock, blobs: blobs)
    exporter = HostClipExporter(store: store, folder: folder, now: { [clock] in clock.now })
  }

  static func rep(_ type: String, _ data: Data) -> PasteboardRepresentation {
    PasteboardRepresentation(type: PasteboardType(type), data: data)
  }

  static func text(_ kind: ClipKind, _ text: String, app: String? = "com.example.editor")
    -> NewClip
  {
    NewClip(
      items: [[rep("public.utf8-plain-text", Data(text.utf8))]], kind: kind, text: text,
      sourceApp: app)
  }

  @discardableResult
  func insert(_ clip: NewClip) throws -> Clip.ID {
    try store.insert(clip).clip.id
  }

  // MARK: text kinds

  @Test(arguments: [ClipKind.text, .link, .color, .code, .json])
  func aTextClipGoesWithItsTextKindAndAppAndNoPaths(kind: ClipKind) throws {
    let id = try insert(Self.text(kind, "value of \(kind)"))
    let clip = try exporter.clip(id)
    #expect(
      clip
        == P.Clip(
          id: String(id), kind: P.ClipKind(rawValue: kind.rawValue)!, text: "value of \(kind)",
          paths: [], sourceApp: "com.example.editor", tags: []))
    #expect(folder.files.isEmpty)
  }

  @Test func everyClipKindHasAWireKind() {
    for kind in ClipKind.allCases {
      #expect(P.ClipKind(kind).rawValue == kind.rawValue)
    }
  }

  /// The wire limit is 16384 UTF-16 units; the cut keeps whole characters
  /// (S1 review item 6), so an emoji across the limit is left out whole.
  @Test func longTextIsCutToTheWireLimitOnAWholeCharacter() throws {
    let text = String(repeating: "a", count: WireText.limit - 1) + "👍🏽" + "tail"
    let id = try insert(Self.text(.text, text))
    let sent = try exporter.clip(id).text
    #expect(sent == String(repeating: "a", count: WireText.limit - 1))
    #expect((sent?.utf16.count ?? 0) <= WireText.limit)
  }

  /// Audit finding 3: the host gets the auto-tags (Sully's "send to chat"
  /// can use them), in wire order, so the same clip always reads the same.
  @Test func theClipGoesWithItsAutoTagsInWireOrder() throws {
    var clip = Self.text(.text, "Traceback (most recent call last)")
    clip.tags = [.terminalOutput, .stackTrace, .error]
    let id = try insert(clip)
    #expect(try exporter.clip(id).tags == [.error, .stackTrace, .terminalOutput])
  }

  @Test(arguments: [
    (AutoTag.error, P.ClipTag.error), (.stackTrace, .stackTrace),
    (.terminalOutput, .terminalOutput), (.json, .json), (.url, .url), (.color, .color),
    (.code, .code),
  ])
  func everyAutoTagHasItsWireTag(tag: AutoTag, wire: P.ClipTag) {
    #expect(P.ClipTag(tag) == wire)
  }

  @Test func aClipWithoutAnAppGoesWithoutOne() throws {
    let id = try insert(Self.text(.text, "x", app: nil))
    #expect(try exporter.clip(id).sourceApp == nil)
  }

  // MARK: images

  @Test func aSmallImageIsWrittenAsAFileWithItsExtension() throws {
    let png = Data((0..<200).map { UInt8($0 % 251) })
    let id = try insert(
      NewClip(items: [[Self.rep("public.png", png)]], kind: .image, text: nil, sourceApp: nil))

    let clip = try exporter.clip(id)

    #expect(clip.kind == .image)
    #expect(clip.paths == ["/exports/clip-\(id).png"])
    #expect(folder.files == ["clip-\(id).png": png])
  }

  /// Large images are blob files with no extension; the host gets a copy
  /// with one, so it can tell a JPEG from a PNG by the name.
  @Test func aLargeImageIsCopiedOutOfItsBlobWithItsExtension() throws {
    let jpeg = Data(repeating: 0xAB, count: ClipStore.inlineLimit + 10)
    let id = try insert(
      NewClip(
        items: [[Self.rep("public.jpeg", jpeg)]], kind: .image, text: nil, sourceApp: nil))

    let clip = try exporter.clip(id)

    #expect(clip.paths == ["/exports/clip-\(id).jpg"])
    #expect(folder.files["clip-\(id).jpg"] == jpeg)
  }

  struct ExtensionRow: Sendable {
    let type: String
    let ext: String
  }

  @Test(arguments: [
    ExtensionRow(type: "public.png", ext: "png"), ExtensionRow(type: "public.tiff", ext: "tiff"),
    ExtensionRow(type: "public.jpeg", ext: "jpg"), ExtensionRow(type: "public.heic", ext: "heic"),
    ExtensionRow(type: "com.compuserve.gif", ext: "gif"),
    ExtensionRow(type: "org.webmproject.webp", ext: "webp"),
  ])
  func eachImageTypeGetsItsExtension(row: ExtensionRow) throws {
    let id = try insert(
      NewClip(
        items: [[Self.rep(row.type, Data([1, 2, 3]))]], kind: .image, text: nil, sourceApp: nil))
    #expect(try exporter.clip(id).paths == ["/exports/clip-\(id).\(row.ext)"])
  }

  /// A copy from a browser holds several types; the first picture type in
  /// pasteboard order is the one the card shows, and the one sent.
  @Test func theFirstPictureTypeIsTheOneSent() throws {
    let tiff = Data([9, 9])
    let id = try insert(
      NewClip(
        items: [
          [
            Self.rep("public.html", Data("<img>".utf8)), Self.rep("public.tiff", tiff),
            Self.rep("public.png", Data([1])),
          ]
        ], kind: .image, text: nil, sourceApp: nil))
    #expect(try exporter.clip(id).paths == ["/exports/clip-\(id).tiff"])
    #expect(folder.files["clip-\(id).tiff"] == tiff)
  }

  @Test func anImageClipWithNoPictureTypeGoesWithNoPath() throws {
    let id = try insert(
      NewClip(
        items: [[Self.rep("com.example.private-image", Data([1]))]], kind: .image, text: nil,
        sourceApp: nil))
    #expect(try exporter.clip(id).paths == [])
    #expect(folder.files.isEmpty)
  }

  /// Exports are copies of clips the user sent; old ones go, so a copy
  /// does not outlive the clip's retention by long.
  @Test func eachImageExportFirstRemovesExportsOlderThanADay() throws {
    let id = try insert(StoreFixtures.image(bytes: 10))
    _ = try exporter.clip(id)
    #expect(folder.sweeps == [clock.now.addingTimeInterval(-HostClipExporter.keepFor)])
    #expect(HostClipExporter.keepFor == 86_400)
  }

  @Test func aTextClipSweepsNothing() throws {
    _ = try exporter.clip(try insert(Self.text(.text, "x")))
    #expect(folder.sweeps.isEmpty)
  }

  /// S16 review 1, item 1: a user who sends one image and no other still
  /// loses the copy after a day. The helper sweeps at start and after each
  /// retention sweep, not only on the next image export.
  @Test func removeOldExportsSweepsWithTheOneDayCutOff() {
    exporter.removeOldExports()
    #expect(folder.sweeps == [clock.now.addingTimeInterval(-HostClipExporter.keepFor)])
  }

  @Test func theRetentionSweepAlsoSweepsExportsAndOtherEventsDoNot() {
    exporter.removeOldExports(after: .stored(1, isNew: true))
    exporter.removeOldExports(after: .failed(.sweep))
    #expect(folder.sweeps.isEmpty)
    exporter.removeOldExports(after: .swept(deleted: 0))
    #expect(folder.sweeps == [clock.now.addingTimeInterval(-HostClipExporter.keepFor)])
  }

  /// A folder that cannot be read must not stop anything else.
  @Test func aSweepThatFailsIsIgnored() throws {
    struct Broken: ExportFolder {
      struct Failure: Error {}
      func write(_ data: Data, named name: String) throws -> URL { throw Failure() }
      func removeFiles(olderThan date: Date) throws { throw Failure() }
      func removeFiles(where shouldRemove: (String) -> Bool) throws { throw Failure() }
    }
    HostClipExporter(store: store, folder: Broken()).removeOldExports()
  }

  // MARK: files

  @Test func filesGoAsTheirPathsInPasteboardOrder() throws {
    let urls = [
      "file:///Users/example/Report%20Final.pdf", "file:///Users/example/Notes.txt",
      "file:///Users/example/Photos/",
    ]
    let id = try insert(
      NewClip(
        items: urls.map { [Self.rep("public.file-url", Data($0.utf8))] }, kind: .file,
        text: "Report Final.pdf", sourceApp: "com.apple.finder"))

    let clip = try exporter.clip(id)

    #expect(clip.kind == .file)
    #expect(
      clip.paths == [
        "/Users/example/Report Final.pdf", "/Users/example/Notes.txt", "/Users/example/Photos",
      ])
    #expect(clip.text == "Report Final.pdf")
    #expect(folder.files.isEmpty)
  }

  @Test func aURLThatIsNotAFileIsLeftOut() throws {
    let id = try insert(
      NewClip(
        items: [
          [Self.rep("public.file-url", Data("https://example.com/a.pdf".utf8))],
          [Self.rep("public.file-url", Data("not a url at all %%%".utf8))],
          [Self.rep("public.file-url", Data("file:///tmp/kept.txt".utf8))],
        ], kind: .file, text: nil, sourceApp: nil))
    #expect(try exporter.clip(id).paths == ["/tmp/kept.txt"])
  }

  // MARK: the event

  @Test func theEventCarriesTheActionIDAndTheClip() throws {
    let id = try insert(Self.text(.text, "hello"))
    let message = try exporter.event(actionID: "send-to-chat", clipID: id)
    #expect(
      message
        == .eventAction(
          P.ActionEventMessage(actionId: "send-to-chat", clip: try exporter.clip(id))))
  }

  @Test func aClipThatIsGoneThrowsAndSendsNothing() {
    #expect(throws: ClipStoreError.clipNotFound(404)) {
      try exporter.event(actionID: "send-to-chat", clipID: 404)
    }
  }
}

/// The real export folder, in a temp folder.
@Suite struct DiskExportFolderTests {
  @Test func itWritesFilesAndRemovesOnlyOldOnes() throws {
    let root = try StoreFixtures.temporaryFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let folder = try DiskExportFolder(folder: root.appendingPathComponent("exports"))

    let old = try folder.write(Data([1]), named: "clip-1.png")
    let fresh = try folder.write(Data([2]), named: "clip-2.png")
    #expect(old.path == root.appendingPathComponent("exports/clip-1.png").path)
    #expect(try Data(contentsOf: fresh) == Data([2]))
    let now = Date()
    try FileManager.default.setAttributes(
      [.modificationDate: now.addingTimeInterval(-2 * 86_400)], ofItemAtPath: old.path)

    try folder.removeFiles(olderThan: now.addingTimeInterval(-86_400))

    #expect(!FileManager.default.fileExists(atPath: old.path))
    #expect(FileManager.default.fileExists(atPath: fresh.path))
  }

  @Test func writingTheSameNameAgainReplacesTheFile() throws {
    let root = try StoreFixtures.temporaryFolder()
    defer { try? FileManager.default.removeItem(at: root) }
    let folder = try DiskExportFolder(folder: root)
    _ = try folder.write(Data([1]), named: "clip-1.png")
    let url = try folder.write(Data([2, 3]), named: "clip-1.png")
    #expect(try Data(contentsOf: url) == Data([2, 3]))
  }

  @Test func itRemovesTheFilesAskedForAndOnlyThose() throws {
    try StoreFixtures.withTemporaryFolder { root in
      let folder = try DiskExportFolder(folder: root)
      let gone = try folder.write(Data([1]), named: "clip-1.png")
      let kept = try folder.write(Data([2]), named: "clip-2.png")

      try folder.removeFiles { $0 == "clip-1.png" }

      #expect(!FileManager.default.fileExists(atPath: gone.path))
      #expect(FileManager.default.fileExists(atPath: kept.path))
    }
  }

  @Test func sweepingAFolderThatIsGoneIsNotAnError() throws {
    let root = try StoreFixtures.temporaryFolder()
    let folder = try DiskExportFolder(folder: root.appendingPathComponent("exports"))
    try FileManager.default.removeItem(at: root)
    try folder.removeFiles(olderThan: Date())
  }
}
