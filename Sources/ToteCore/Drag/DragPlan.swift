import Foundation
import UniformTypeIdentifiers

/// What a dragged card offers to the app it is dropped on (DESIGN.md
/// section 2: drag out "with the original data types"). ToteUI turns it into
/// pasteboard writers; every choice of what to offer is made here.
public struct DragPlan: Sendable, Equatable {
  /// One per pasteboard item of the copy: a copy of three files drags as
  /// three items, so the receiving app gets three files, not one.
  public var items: [DragItem]

  public init(items: [DragItem]) {
    self.items = items
  }
}

public struct DragItem: Sendable, Equatable {
  /// The item's types in pasteboard order (the source app's preferred type
  /// first), so the receiving app picks the same type it would on paste.
  public var representations: [DragRepresentation]
  /// A file for apps that take only files (Finder, the Desktop). Only for
  /// an image that was not copied from a file.
  public var filePromise: DragFilePromise?

  public init(representations: [DragRepresentation], filePromise: DragFilePromise? = nil) {
    self.representations = representations
    self.filePromise = filePromise
  }
}

public struct DragRepresentation: Sendable, Equatable {
  public var type: PasteboardType
  public var data: DragData

  public init(type: PasteboardType, data: DragData) {
    self.type = type
    self.data = data
  }
}

/// Where the bytes of one offered type come from.
public enum DragData: Sendable, Equatable {
  /// Small data, already read from the database.
  case bytes(Data)
  /// A blob file. Read only when the receiving app asks for this type, so a
  /// drag start never loads a 200 MB image it may never need (the same
  /// reason AGENTS.md rule 4 sends large data by path).
  case blob(URL)
  /// A colour value. ToteUI encodes it as an `NSColor`: AppKit's archive
  /// format cannot be made without AppKit.
  case color(DetectedColor)
}

/// A file the drop target asks Tote to write (`NSFilePromiseProvider`).
public struct DragFilePromise: Sendable, Equatable {
  /// The file's type, for example `public.png`.
  public var fileType: PasteboardType
  /// The name the file gets, for example `Image.png`.
  public var fileName: String
  public var data: DragData

  public init(fileType: PasteboardType, fileName: String, data: DragData) {
    self.fileType = fileType
    self.fileName = fileName
    self.data = data
  }
}

public enum DragPlanner {
  /// A copy with more items than this is not dragged at all.
  ///
  /// A drag starts inside one mouse event, so the plan is read on the main
  /// thread; one copy can hold any number of files. Above the limit the
  /// card does not drag, rather than hang the pointer or drop only some of
  /// the files without a word (slices/S13.md, open points).
  public static let itemLimit = 5_000

  /// The type AppKit uses for an `NSColor` on the pasteboard.
  public static let colorType = PasteboardType("com.apple.cocoa.pasteboard.color")

  static let fileURLType = PasteboardType("public.file-url")

  /// The image type the promised file gets, best first. A file the user
  /// drops on the Desktop should be a PNG or JPEG they can open anywhere,
  /// even when the copying app listed TIFF first.
  static let promiseImagePreference: [PasteboardType] = [
    "public.png", "public.jpeg", "public.heic", "public.heif", "com.compuserve.gif",
    "public.tiff",
  ].map { PasteboardType($0) }

  /// A colour text longer than this is not parsed. Detection gives the
  /// colour kind only to short text, but a scan of a huge text must not
  /// depend on that.
  static let colorTextLimit = 256

  /// The plan for a stored clip, or `nil` when it has nothing to drag (no
  /// type left to offer, or more than `itemLimit` items).
  ///
  /// - Parameter representations: the clip's stored types, ordered by item
  ///   and pasteboard position (`ClipStore.representations` order).
  public static func plan(
    kind: ClipKind, text: String?, isScreenshot: Bool, representations: [StoredRepresentation]
  ) -> DragPlan? {
    var grouped: [[StoredRepresentation]] = []
    var lastItem: Int?
    for representation in representations {
      if representation.item != lastItem {
        grouped.append([])
        lastItem = representation.item
      }
      grouped[grouped.count - 1].append(representation)
    }
    guard grouped.count <= itemLimit else { return nil }

    var items: [DragItem] = []
    var promisedImages = 0
    for stored in grouped {
      // The same types paste leaves out: Tote's own-write marker, and the
      // never-stored markers (AGENTS.md rule 6).
      let kept = stored.filter { !PasteContent.notWrittenBack.contains($0.type) }
      guard !kept.isEmpty else { continue }
      var item = DragItem(
        representations: kept.map { DragRepresentation(type: $0.type, data: data(of: $0)) })
      if let image = promiseImage(in: kept) {
        promisedImages += 1
        item.filePromise = promise(
          for: image, number: promisedImages, base: isScreenshot ? "Screenshot" : "Image")
      }
      items.append(item)
    }
    guard !items.isEmpty else { return nil }

    if kind == .color, let color = color(in: text),
      !items.contains(where: { $0.representations.contains { $0.type == colorType } })
    {
      items[0].representations.append(DragRepresentation(type: colorType, data: .color(color)))
    }
    return DragPlan(items: items)
  }

  private static func data(of representation: StoredRepresentation) -> DragData {
    switch representation.content {
    case .inline(let data): .bytes(data)
    case .blob(_, let url): .blob(url)
    }
  }

  /// The image to promise as a file, or `nil`. An item that already names a
  /// file (copied in Finder) is dragged as that file: a second, promised
  /// copy would make Finder write a duplicate.
  private static func promiseImage(in item: [StoredRepresentation]) -> StoredRepresentation? {
    guard !item.contains(where: { $0.type == fileURLType }) else { return nil }
    for preferred in promiseImagePreference {
      if let match = item.first(where: { $0.type == preferred }) { return match }
    }
    return item.first { representation in
      UTType(representation.type.rawValue)?.conforms(to: .image) == true
    }
  }

  private static func promise(for image: StoredRepresentation, number: Int, base: String)
    -> DragFilePromise
  {
    let fileExtension = UTType(image.type.rawValue)?.preferredFilenameExtension ?? "png"
    let name = number == 1 ? base : "\(base) \(number)"
    return DragFilePromise(
      fileType: image.type, fileName: "\(name).\(fileExtension)", data: data(of: image))
  }

  private static func color(in text: String?) -> DetectedColor? {
    guard let text, text.utf8.count <= colorTextLimit else { return nil }
    return ContentDetector.parseColor(text)
  }
}
