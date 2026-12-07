import Foundation

/// Removes temp folders a text capture left behind.
///
/// `SystemScreenAreaCapture` writes the selected area (screen content) to a
/// new `tote-text-capture-*` folder and deletes it as soon as it is read. A
/// helper that exits during a capture (the host quit, a crash, SIGKILL)
/// cannot delete it, and an orphaned `screencapture` may still write a
/// picture there later. The helper calls this at launch so no picture of
/// the screen stays on disk.
public enum TextCaptureLeftovers {
  public static let prefix = "tote-text-capture-"
  /// Folders younger than this are left alone: another helper (a second
  /// host app) may be capturing into one right now. Longer than
  /// `ShelfTools.selectionTimeLimit`.
  public static let minimumAge: TimeInterval = 600

  /// Deletes every `tote-text-capture-*` folder directly in `folder` last
  /// changed more than `minimumAge` before `now`. Files and other names are
  /// kept. Returns how many folders were removed.
  @discardableResult
  public static func remove(
    in folder: URL, now: Date, fileManager: FileManager = .default
  ) -> Int {
    let keys: [URLResourceKey] = [.isDirectoryKey, .contentModificationDateKey]
    guard
      let entries = try? fileManager.contentsOfDirectory(
        at: folder, includingPropertiesForKeys: keys)
    else { return 0 }
    var removed = 0
    for entry in entries where entry.lastPathComponent.hasPrefix(prefix) {
      guard let values = try? entry.resourceValues(forKeys: Set(keys)),
        values.isDirectory == true,
        let changed = values.contentModificationDate,
        now.timeIntervalSince(changed) > minimumAge
      else { continue }
      if (try? fileManager.removeItem(at: entry)) != nil { removed += 1 }
    }
    return removed
  }
}
