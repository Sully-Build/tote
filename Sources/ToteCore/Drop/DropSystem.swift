import Foundation

/// What a drag carries, as drop intake reads it (AGENTS.md rule 2).
/// Production passes the drag's own pasteboard as
/// `SystemPasteboard(info.draggingPasteboard)`; tests use a fake, so no test
/// reads a real drag.
///
/// Main actor only, like `PasteboardSource`: a drag pasteboard is an
/// `NSPasteboard`, and pasteboard calls off the main thread crashed with
/// Apple's privacy preview on (RESEARCH.md section 6).
@MainActor public protocol DropSource: AnyObject {
  /// The types of each dragged item, in item order, without reading any
  /// content. `nil` means the drag source did not answer; `[]` means the
  /// drag carries no items.
  func itemTypes() -> [[PasteboardType]]?

  /// The data of one type of one item. `nil` means the drag source could
  /// not give this type.
  func data(forType type: PasteboardType, itemAt index: Int) -> Data?
}

/// `SystemPasteboard` already reads any `NSPasteboard`, the drag pasteboard
/// included.
extension SystemPasteboard: DropSource {}

/// Turns a file reference URL into a file path URL (AGENTS.md rule 2: the
/// file system). Finder can put file reference URLs
/// (`file:///.file/id=…`) on a drag. They name the file by its id on the
/// volume, not by path, so a clip that kept one would show no file name and
/// would not be a link to a path, which is what a dropped file must be
/// (R2 decision 1).
public protocol FileReferenceResolver: Sendable {
  /// The file's path URL, or `nil` when the file is gone.
  ///
  /// Takes the URL as text: on a file reference URL, even `URL(string:)`
  /// asks the file system (a gone file's URL reads back as
  /// `com-apple-unresolvable-file-reference-url:`), so only the real
  /// resolver makes one.
  func filePathURL(forReference text: String) -> URL?
}

/// The real resolver. It reads only the file's metadata, never its content,
/// and copies nothing.
public struct SystemFileReferenceResolver: FileReferenceResolver {
  public init() {}

  public func filePathURL(forReference text: String) -> URL? {
    URL(string: text).flatMap { ($0 as NSURL).filePathURL }
  }
}
