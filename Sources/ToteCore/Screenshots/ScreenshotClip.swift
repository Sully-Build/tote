import Foundation
import UniformTypeIdentifiers

/// Turns a screenshot file into a clip to store.
public enum ScreenshotClip {
  /// The Screenshot app, so the card shows its icon and name.
  public static let sourceApp = "com.apple.screenshot.launcher"
  public static let sourceAppName = "Screenshot"

  /// One item holding the file's bytes under the file's image type, as if
  /// the image had been copied. `nil` for a file that is not an image (a
  /// screen recording) or is empty.
  ///
  /// The type comes from the file extension: macOS names the file after the
  /// format it wrote (`com.apple.screencapture type`). Which files are
  /// screenshots is decided by the screen capture mark, not here.
  public static func newClip(file: URL, data: Data) -> NewClip? {
    guard !data.isEmpty,
      let type = UTType(filenameExtension: file.pathExtension.lowercased()),
      type.conforms(to: .image) || type.conforms(to: .pdf)
    else { return nil }
    return NewClip(
      items: [[PasteboardRepresentation(type: .init(type.identifier), data: data)]],
      kind: .image, text: nil, sourceApp: sourceApp, sourceAppName: sourceAppName,
      isScreenshot: true)
  }
}
