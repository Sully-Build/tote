import Foundation

/// What one drop into the notch came to (item R2a). Holds an id and rule
/// reasons only, never content (AGENTS.md rule 7), so it is safe to log.
public enum DropOutcome: Equatable, Sendable {
  /// The clip is in the history: new, or an older equal clip moved to the
  /// top (dedupe, as for a copy). The shelf shows it first and selected.
  case stored(Clip.ID)
  case skipped(DropSkipReason)
  /// The host's first settings have not arrived, so the rules are unknown
  /// and nothing is stored yet (W1). Nothing was read.
  case notReady
  /// The store could not write the clip.
  case failed
}

/// Why a drop was not stored.
public enum DropSkipReason: Equatable, Sendable {
  /// A capture rule refused it, exactly as it would refuse a copy (S4):
  /// pause, a never-stored or skipped type, an ignored app, the size limit,
  /// or a pattern check.
  case rule(CopySkipReason)
  /// The drag carries no file, image or text Tote keeps, or every read of
  /// one failed.
  case nothingToStore
  /// The drag source did not answer for its type list.
  case unreadable
  /// The drag carries Tote's own-write marker: Tote wrote it.
  case ownWrite
}

/// The part of a drag that becomes the clip. One drop makes one clip of
/// one kind (R2 decision 2).
public enum DropKind: Equatable, Sendable {
  /// Every dragged file, saved as a link to its path (R2 decision 1).
  case files
  case image
  /// Plain text, and rich text when the drag has it.
  case text
}

/// Turns what a drag carries into the copy the pipeline stores. Pure but
/// for the `DropSource` and `FileReferenceResolver` it is handed, so every
/// rule has a table test.
///
/// Unlike a copy, a drop does not keep every type it carries. A drag holds
/// types a copy never has: file promises (`com.apple.pasteboard
/// .promised-file-url`), which make the source app write a file when read,
/// and app internals of any size. So only the types of one kind are read
/// and kept, chosen from the type list before any content is read.
public enum DropIntake {
  static let fileURLType = PasteboardType("public.file-url")
  /// The image and text types type detection (S5) knows, so the kind a drop
  /// is read as is the kind detection then gives it.
  static let imageTypes: Set<PasteboardType> = Set(
    ContentDetector.imageTypes.map { PasteboardType($0) })
  static let textTypes: Set<PasteboardType> = Set(
    ContentDetector.textTypes.map { PasteboardType($0) })

  /// The kind a drop is read as, from its type list alone, or `nil` when it
  /// carries no file, image or text.
  ///
  /// Files win over everything: a dragged image file also carries its icon
  /// as an image, and the user dragged the file. Between an image and text
  /// the type listed first wins, the same order rule detection uses for a
  /// copy (S5): rich text from Pages or Word that carries a picture of
  /// itself lists its text first and stays text; a web image that carries
  /// its link lists the image first and stays an image.
  public static func kind(of itemTypes: [[PasteboardType]]) -> DropKind? {
    let types = itemTypes.flatMap(\.self)
    if types.contains(fileURLType) { return .files }
    let firstImage = types.firstIndex(where: imageTypes.contains)
    let firstText = types.firstIndex(where: textTypes.contains)
    switch (firstImage, firstText) {
    case (nil, nil): return nil
    case (.some, nil): return .image
    case (nil, .some): return .text
    case (let image?, let text?): return text < image ? .text : .image
    }
  }

  /// The checks that need no content: Tote's own write, pause, the
  /// never-stored and skipped types (AGENTS.md rule 6), the ignored apps,
  /// and whether the drag holds anything Tote keeps. `nil` when the drop
  /// may be read. Call it as often as needed (on drag enter, for example):
  /// it reads nothing from the drag.
  public static func refusal(
    types itemTypes: [[PasteboardType]], sourceApp: SourceApp?, rules: CaptureRules
  ) -> DropSkipReason? {
    let types = itemTypes.flatMap(\.self)
    if types.contains(.toteOwnWrite) { return .ownWrite }
    let candidate = CopyCandidate(
      types: types.map(\.rawValue), sourceAppBundleID: sourceApp?.bundleID)
    if case .skip(let reason) = CaptureFilter.decide(candidate, rules: rules) {
      return .rule(reason)
    }
    return kind(of: itemTypes) == nil ? .nothingToStore : nil
  }

  /// What reading a drop gave.
  enum Read: Equatable, Sendable {
    /// Ready for the pipeline: the rest of the rules, detection, the store.
    case copy(CapturedCopy)
    case skipped(DropSkipReason)
  }

  /// Reads a drop now, on the main actor, while the drag still holds its
  /// data.
  ///
  /// Order: the type list, then every check that needs no content
  /// (`refusal`), so a paused Tote or a concealed drag reads nothing more;
  /// then the source app marker; then only the kind's types, item by item.
  /// The size limit is checked after each read: a drag larger than it stops
  /// at the first read that passes the limit, so a 500 MB drop is never read
  /// whole only to be refused.
  ///
  /// - Parameter sourceApp: the app the drag came from, when the caller
  ///   knows it. A drag's own `org.nspasteboard.source` marker wins, as for
  ///   a copy.
  @MainActor static func read(
    _ drop: any DropSource, rules: CaptureRules, sourceApp: SourceApp?,
    files: any FileReferenceResolver, at date: Date
  ) -> Read {
    guard let itemTypes = drop.itemTypes() else { return .skipped(.unreadable) }
    // Pause and types first, with no app: a paused Tote must not read even
    // the marker.
    if let reason = refusal(types: itemTypes, sourceApp: nil, rules: rules) {
      return .skipped(reason)
    }
    let app = marker(in: drop, itemTypes: itemTypes) ?? sourceApp
    if let reason = refusal(types: itemTypes, sourceApp: app, rules: rules) {
      return .skipped(reason)
    }
    // `refusal` found a kind, so this never falls back.
    let kind = kind(of: itemTypes) ?? .text

    var items: [CapturedCopy.Item] = []
    var byteCount = 0
    for (index, types) in itemTypes.enumerated() {
      var item = CapturedCopy.Item(representations: [])
      for type in types where belongs(type, to: kind) {
        guard var data = drop.data(forType: type, itemAt: index) else {
          item.missingTypes.append(type)
          continue
        }
        byteCount += data.count
        if let limit = rules.maxItemBytes, byteCount > limit {
          return .skipped(.rule(.tooLarge(byteCount: byteCount, limit: limit)))
        }
        if kind == .files {
          guard let link = fileLink(data, files: files) else { continue }
          data = link
        }
        item.representations.append(.init(type: type, data: data))
      }
      if !item.representations.isEmpty { items.append(item) }
    }
    guard !items.isEmpty else { return .skipped(.nothingToStore) }
    // A drop is not a pasteboard change, so it has no change count: 0, as a
    // tool clip (S15).
    return .copy(CapturedCopy(changeCount: 0, capturedAt: date, sourceApp: app, items: items))
  }

  private static func belongs(_ type: PasteboardType, to kind: DropKind) -> Bool {
    switch kind {
    case .files: type == fileURLType
    case .image: imageTypes.contains(type)
    case .text: textTypes.contains(type)
    }
  }

  /// The drag's `org.nspasteboard.source` marker, if set. Its data is a
  /// bundle id, not clip content.
  @MainActor private static func marker(in drop: any DropSource, itemTypes: [[PasteboardType]])
    -> SourceApp?
  {
    for (index, types) in itemTypes.enumerated() where types.contains(.source) {
      guard let data = drop.data(forType: .source, itemAt: index),
        let id = String(data: data.prefix(1_024), encoding: .utf8)?
          .trimmingCharacters(in: .whitespacesAndNewlines),
        !id.isEmpty
      else { continue }
      return SourceApp(bundleID: id)
    }
    return nil
  }

  /// A `public.file-url` as a link to a path, or `nil` when it names no
  /// file. A path URL is kept byte for byte, so a dropped file and the same
  /// file copied in Finder are one clip (dedupe). A file reference URL is
  /// turned into the path URL it names; one whose file is gone is left out.
  ///
  /// The text is taken apart with `URLComponents`, never `URL`: on a file
  /// reference URL, `URL` asks the file system (AGENTS.md rule 2).
  static func fileLink(_ data: Data, files: any FileReferenceResolver) -> Data? {
    guard
      let text = String(data: data, encoding: .utf8)?
        .trimmingCharacters(in: .whitespacesAndNewlines),
      let path = filePath(of: text)
    else { return nil }
    guard isFileReference(path) else { return data }
    guard let resolved = files.filePathURL(forReference: text),
      let resolvedPath = filePath(of: resolved.absoluteString), !isFileReference(resolvedPath)
    else { return nil }
    return Data(resolved.absoluteString.utf8)
  }

  /// The percent-encoded path of a `file:` URL, or `nil` when the text is
  /// not one or names no path.
  private static func filePath(of text: String) -> String? {
    guard let parts = URLComponents(string: text), parts.scheme?.lowercased() == "file",
      !parts.percentEncodedPath.isEmpty
    else { return nil }
    return parts.percentEncodedPath
  }

  /// `/.file/id=…`: the path Finder uses for a file reference URL.
  private static func isFileReference(_ path: String) -> Bool {
    path.hasPrefix("/.file/id=")
  }
}
