import Foundation

/// Where macOS saves screenshots.
public enum ScreenshotLocation {
  /// The folder to watch for a `com.apple.screencapture location` value.
  ///
  /// macOS saves to the Desktop when the value is not set or names a folder
  /// that does not exist (for example an unplugged drive), so this does too.
  /// A relative path or `~user` has no clear meaning; the Desktop is used.
  public static func resolve(setting: String?, home: URL, isDirectory: (URL) -> Bool) -> URL {
    let desktop = home.appendingPathComponent("Desktop", isDirectory: true).standardizedFileURL
    guard let path = absolutePath(setting, home: home) else { return desktop }
    let folder = URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL
    return isDirectory(folder) ? folder : desktop
  }

  private static func absolutePath(_ setting: String?, home: URL) -> String? {
    guard let raw = setting?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
      return nil
    }
    if raw.hasPrefix("file://") {
      guard let url = URL(string: raw), url.isFileURL else { return nil }
      return url.path
    }
    if raw == "~" { return home.path }
    if raw.hasPrefix("~/") { return home.path + "/" + raw.dropFirst(2) }
    return raw.hasPrefix("/") ? raw : nil
  }
}
