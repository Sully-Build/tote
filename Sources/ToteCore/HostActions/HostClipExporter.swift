import Foundation

/// Where the files of exported clips go: `dataDir/exports/`. Behind a
/// protocol (AGENTS.md rule 2) so exporter tests do not write to disk.
public protocol ExportFolder: Sendable {
  /// Writes `data` as `name`, replacing a file of that name. Returns its
  /// absolute URL.
  func write(_ data: Data, named name: String) throws -> URL
  /// Removes every file last written before `date`.
  func removeFiles(olderThan date: Date) throws
  /// Removes every file whose name `shouldRemove` picks (R6: the exports
  /// of a deleted clip).
  func removeFiles(where shouldRemove: (String) -> Bool) throws
}

/// The production export folder.
public struct DiskExportFolder: ExportFolder {
  public let folder: URL

  public init(folder: URL) throws {
    self.folder = folder
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
  }

  public func write(_ data: Data, named name: String) throws -> URL {
    // The folder may have been removed while the helper ran.
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let url = folder.appendingPathComponent(name, isDirectory: false)
    // Atomic: a host that reads the file while the same clip is sent again
    // keeps reading the whole old file, never half a new one.
    try data.write(to: url, options: .atomic)
    return url
  }

  public func removeFiles(olderThan date: Date) throws {
    try removeEntries(pickedBy: { url in
      let written = try? url.resourceValues(forKeys: [.contentModificationDateKey])
        .contentModificationDate
      return written.map { $0 < date } ?? false
    })
  }

  public func removeFiles(where shouldRemove: (String) -> Bool) throws {
    try removeEntries(pickedBy: { url in shouldRemove(url.lastPathComponent) })
  }

  private func removeEntries(pickedBy pick: (URL) -> Bool) throws {
    let names: [String]
    do {
      names = try FileManager.default.contentsOfDirectory(atPath: folder.path)
    } catch CocoaError.fileReadNoSuchFile {
      return
    }
    for name in names {
      let url = folder.appendingPathComponent(name, isDirectory: false)
      if pick(url) { try? FileManager.default.removeItem(at: url) }
    }
  }
}

/// Builds the clip a host action sends (`event.action`), from the store.
///
/// Large data never crosses stdio (AGENTS.md rule 4): an image goes as a
/// file the exporter writes with the extension of its type (a blob file has
/// none, and the host decides what a file is by its name); files go as the
/// paths that were copied. Text is cut to the wire limit on a whole
/// character. Runs only when the user picks an action (DESIGN.md
/// decision 5); nothing here logs content (rule 7).
public struct HostClipExporter: Sendable {
  /// How long an exported image stays. The host has the path for that
  /// long; after it, the copy goes, so it does not outlive the clip's own
  /// retention by more than a day.
  public static let keepFor: TimeInterval = 86_400

  public let store: ClipStore
  public let folder: any ExportFolder
  let now: @Sendable () -> Date

  public init(
    store: ClipStore, folder: any ExportFolder, now: @escaping @Sendable () -> Date = Date.init
  ) {
    self.store = store
    self.folder = folder
    self.now = now
  }

  /// Removes exports older than `keepFor`. The helper calls it at start
  /// and after each retention sweep, so a copy goes after about a day even
  /// when no other image is ever sent. Errors are ignored: a folder that
  /// cannot be read must not stop the helper.
  public func removeOldExports() {
    try? folder.removeFiles(olderThan: now().addingTimeInterval(-Self.keepFor))
  }

  /// Sweeps the exports when the pipeline has just run its retention sweep
  /// (hourly, and when retention changes); other events do nothing.
  public func removeOldExports(after event: PipelineEvent) {
    if case .swept = event { removeOldExports() }
  }

  /// Removes the exports of a deleted clip (R6) when its undo window
  /// ends: the copy of its image is Tote's own data for the clip. Errors
  /// are ignored, as for the age sweep.
  public func removeExports(of id: Clip.ID) {
    try? folder.removeFiles { Self.clipID(ofExportNamed: $0) == id }
  }

  /// Removes the exports of every clip the store no longer has. Run at
  /// launch: a delete whose undo window never ended (the helper crashed
  /// or was killed) left its export behind. A clip that cannot be read
  /// keeps its export; a read error must not look like a delete.
  public func removeExportsOfDeletedClips() {
    try? folder.removeFiles { name in
      guard let id = Self.clipID(ofExportNamed: name) else { return false }
      do {
        return try store.clip(id: id) == nil
      } catch {
        return false
      }
    }
  }

  /// The clip an export file belongs to: `clip-<id>.<extension>`, the name
  /// `imagePath(of:)` writes. `nil` for any other name.
  static func clipID(ofExportNamed name: String) -> Clip.ID? {
    guard name.hasPrefix("clip-") else { return nil }
    let rest = name.dropFirst("clip-".count).split(
      separator: ".", maxSplits: 1, omittingEmptySubsequences: false)
    guard rest.count == 2, imageExtensions.values.contains(String(rest[1])),
      rest[0].allSatisfy({ $0.isASCII && $0.isNumber }), let id = Clip.ID(rest[0])
    else { return nil }
    return id
  }

  /// The message for a picked action. Throws when the clip is gone or its
  /// data cannot be read; then nothing is sent.
  public func event(actionID: String, clipID: Clip.ID) throws -> ToteProtocol.HelperMessage {
    .eventAction(ToteProtocol.ActionEventMessage(actionId: actionID, clip: try clip(clipID)))
  }

  public func clip(_ id: Clip.ID) throws -> ToteProtocol.Clip {
    guard let clip = try store.clip(id: id) else { throw ClipStoreError.clipNotFound(id) }
    let paths: [String]
    switch clip.kind {
    case .image: paths = try imagePath(of: clip).map { [$0] } ?? []
    case .file: paths = try filePaths(of: clip)
    case .text, .link, .color, .code, .json: paths = []
    }
    // In wire order, so the same clip always reads the same to the host.
    let tags = try store.tags(of: id).map(ToteProtocol.ClipTag.init)
    return .forHost(
      id: String(id), kind: ToteProtocol.ClipKind(clip.kind), text: clip.text, paths: paths,
      sourceApp: clip.sourceApp,
      tags: ToteProtocol.ClipTag.allCases.filter(tags.contains))
  }

  /// File name extensions for the picture types a card draws.
  static let imageExtensions: [PasteboardType: String] = [
    "public.png": "png", "public.tiff": "tiff", "public.jpeg": "jpg", "public.heic": "heic",
    "com.compuserve.gif": "gif", "org.webmproject.webp": "webp",
  ].reduce(into: [:]) { $0[PasteboardType($1.key)] = $1.value }

  /// The first picture type in pasteboard order, the one the card shows.
  private func imagePath(of clip: Clip) throws -> String? {
    guard
      let picture = try store.representations(clipID: clip.id).first(where: {
        Self.imageExtensions[$0.type] != nil
      }), let ext = Self.imageExtensions[picture.type]
    else { return nil }
    let data = try store.data(of: picture)
    // Old exports go first; a failed sweep must not stop the user's send.
    removeOldExports()
    return try folder.write(data, named: "clip-\(clip.id).\(ext)").path
  }

  /// Every `public.file-url` that names a file, in pasteboard order.
  private func filePaths(of clip: Clip) throws -> [String] {
    try store.representations(clipID: clip.id)
      .filter { $0.type == ClipStore.fileURLType }
      .compactMap { representation in
        let data = try store.data(of: representation)
        guard
          let text = String(data: data.prefix(64 * 1024), encoding: .utf8),
          let url = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines)),
          url.isFileURL
        else { return nil }
        return url.path
      }
  }
}

extension ToteProtocol.ClipTag {
  /// The store keeps tags by `AutoTag` raw value (`stack-trace`); the wire
  /// uses lowerCamelCase (`stackTrace`). The switch makes a new tag on
  /// either side a build error here.
  public init(_ tag: AutoTag) {
    switch tag {
    case .error: self = .error
    case .stackTrace: self = .stackTrace
    case .terminalOutput: self = .terminalOutput
    case .json: self = .json
    case .url: self = .url
    case .color: self = .color
    case .code: self = .code
    }
  }
}

extension ToteProtocol.ClipKind {
  /// Raw values match; the switch makes a new kind on either side a build
  /// error here instead of a crash.
  public init(_ kind: ClipKind) {
    switch kind {
    case .text: self = .text
    case .link: self = .link
    case .image: self = .image
    case .file: self = .file
    case .color: self = .color
    case .code: self = .code
    case .json: self = .json
    }
  }
}
