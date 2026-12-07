import CoreServices
import Foundation

/// The real file system for the screenshot watcher. Reads file metadata
/// only, never file content.
@MainActor public final class SystemScreenshotFileSystem: ScreenshotFileSystem {
  /// The extended attribute macOS writes on each screenshot it saves.
  /// Spotlight's `kMDItemIsScreenCapture` comes from it, so reading it
  /// directly works at once after the rename and with Spotlight turned off.
  public static let screenCaptureAttribute = "com.apple.metadata:kMDItemIsScreenCapture"

  public init() {}

  public func isDirectory(_ url: URL) -> Bool {
    var status = stat()
    guard stat(url.path, &status) == 0 else { return false }
    return status.st_mode & S_IFMT == S_IFDIR
  }

  public func contents(of folder: URL) -> [URL]? {
    try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
  }

  /// `lstat`, so a link to a screenshot elsewhere is not a screenshot here.
  /// Not `URL.resourceValues`, which can give a cached value for a path that
  /// was just renamed.
  public func info(at url: URL) -> ScreenshotFileInfo? {
    var status = stat()
    guard lstat(url.path, &status) == 0 else { return nil }
    let isRegularFile = status.st_mode & S_IFMT == S_IFREG
    let birth = status.st_birthtimespec
    return ScreenshotFileInfo(
      identity: FileIdentity(
        device: UInt64(bitPattern: Int64(status.st_dev)), inode: status.st_ino),
      isRegularFile: isRegularFile,
      isHidden: url.lastPathComponent.hasPrefix(".") || status.st_flags & UInt32(UF_HIDDEN) != 0,
      createdAt: Date(
        timeIntervalSince1970: TimeInterval(birth.tv_sec) + TimeInterval(birth.tv_nsec) / 1e9),
      isScreenCapture: isRegularFile && Self.isMarkedAsScreenCapture(url))
  }

  /// The attribute first; Spotlight as a fallback for a file whose
  /// attributes were dropped but which Spotlight still knows.
  static func isMarkedAsScreenCapture(_ url: URL) -> Bool {
    if let marked = attributeValue(url) { return marked }
    guard let item = MDItemCreateWithURL(kCFAllocatorDefault, url as CFURL),
      let value = MDItemCopyAttribute(item, "kMDItemIsScreenCapture" as CFString)
    else { return false }
    return (value as? Bool) ?? (value as? NSNumber)?.boolValue ?? false
  }

  /// `nil` when the file has no such attribute.
  private static func attributeValue(_ url: URL) -> Bool? {
    let size = getxattr(url.path, screenCaptureAttribute, nil, 0, 0, XATTR_NOFOLLOW)
    guard size > 0, size <= 4096 else { return nil }
    var bytes = [UInt8](repeating: 0, count: size)
    let read = getxattr(url.path, screenCaptureAttribute, &bytes, size, 0, XATTR_NOFOLLOW)
    guard read > 0 else { return nil }
    let plist = try? PropertyListSerialization.propertyList(
      from: Data(bytes.prefix(read)), format: nil)
    return (plist as? Bool) ?? (plist as? NSNumber)?.boolValue ?? false
  }
}

/// Reads `com.apple.screencapture location` from the user's preferences.
/// Reading another app's preferences needs no permission.
public struct SystemScreenshotSettings: ScreenshotSettingsSource {
  public init() {}

  public func configuredLocation() -> String? {
    let domain = "com.apple.screencapture" as CFString
    // Another process (the Screenshot app) writes this value. Without the
    // sync, this process can keep answering with the value it read first,
    // and a moved screenshot folder would never be followed (W2).
    CFPreferencesAppSynchronize(domain)
    return CFPreferencesCopyAppValue("location" as CFString, domain) as? String
  }
}

/// Reads screenshot files with Foundation. The first read in the Desktop
/// folder can show the macOS "access files in your Desktop folder" prompt;
/// that is why screenshot history is off until the user turns it on
/// (questions.md Q10).
public struct SystemScreenshotFileReader: ScreenshotFileReader {
  public init() {}

  public func byteCount(of url: URL) throws -> Int {
    let size = try FileManager.default.attributesOfItem(atPath: url.path)[.size]
    return (size as? NSNumber)?.intValue ?? 0
  }

  public func contents(of url: URL) throws -> Data {
    try Data(contentsOf: url)
  }
}
