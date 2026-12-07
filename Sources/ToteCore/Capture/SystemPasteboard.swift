import AppKit

/// The real pasteboard. Only this file and `SystemFrontmostApp` touch AppKit
/// for capture; everything they return is checked by `ClipboardWatcher`.
@MainActor public final class SystemPasteboard: PasteboardSource {
  private let pasteboard: NSPasteboard

  /// The helper passes `.general`; tests pass a private named pasteboard.
  /// No default, so a test cannot reach the user's clipboard by mistake.
  public init(_ pasteboard: NSPasteboard) {
    self.pasteboard = pasteboard
  }

  public var changeCount: Int { pasteboard.changeCount }

  public var accessBehavior: PasteboardAccessBehavior {
    guard #available(macOS 15.4, *) else { return .alwaysAllow }
    return PasteboardAccessBehavior(pasteboard.accessBehavior)
  }

  /// The items of the last type read, kept so each data read does not ask
  /// the pasteboard server for the item list again.
  private var cachedItems: (changeCount: Int, items: [NSPasteboardItem])?

  public func itemTypes() -> [[PasteboardType]]? {
    // `pasteboardItems` is `nil` when the read fails; `[]` when cleared.
    guard let items = currentItems() else { return nil }
    return items.map { item in item.types.map { PasteboardType($0.rawValue) } }
  }

  public func data(forType type: PasteboardType, itemAt index: Int) -> Data? {
    guard let items = currentItems(), items.indices.contains(index) else { return nil }
    return items[index].data(forType: NSPasteboard.PasteboardType(type.rawValue))
  }

  private func currentItems() -> [NSPasteboardItem]? {
    let count = pasteboard.changeCount
    if let cachedItems, cachedItems.changeCount == count { return cachedItems.items }
    guard let items = pasteboard.pasteboardItems else {
      cachedItems = nil
      return nil
    }
    cachedItems = (count, items)
    return items
  }

  /// Puts items on the pasteboard as Tote's own write, so the watcher skips
  /// them instead of recording a paste from history as a new copy. Every
  /// item carries the marker, so it survives an app that keeps only one item.
  ///
  /// Refuses (returns false, pasteboard untouched) when there is nothing to
  /// write, because `clearContents()` would otherwise leave the user's
  /// clipboard empty. If `writeObjects` itself fails after the clear, the
  /// pasteboard is left empty and the caller (S8) must report it.
  @discardableResult public func writeOwn(_ items: [CapturedCopy.Item]) -> Bool {
    guard !items.isEmpty, items.allSatisfy({ !$0.representations.isEmpty }) else {
      return false
    }
    let pasteboardItems = items.map { item in
      let pasteboardItem = NSPasteboardItem()
      for representation in item.representations {
        pasteboardItem.setData(
          representation.data, forType: NSPasteboard.PasteboardType(representation.type.rawValue))
      }
      pasteboardItem.setData(
        Data(), forType: NSPasteboard.PasteboardType(PasteboardType.toteOwnWrite.rawValue))
      return pasteboardItem
    }
    pasteboard.clearContents()
    return pasteboard.writeObjects(pasteboardItems)
  }
}

extension PasteboardAccessBehavior {
  /// A state a later macOS adds is treated as `.default` (not read in the
  /// background): reading on a guess could show an alert on every copy.
  @available(macOS 15.4, *)
  init(_ behavior: NSPasteboard.AccessBehavior) {
    switch behavior {
    case .default: self = .default
    case .ask: self = .ask
    case .alwaysAllow: self = .alwaysAllow
    case .alwaysDeny: self = .alwaysDeny
    @unknown default: self = .default
    }
  }
}

/// The real frontmost app, from `NSWorkspace`.
@MainActor public final class SystemFrontmostApp: FrontmostAppSource {
  public init() {}

  public var frontmostApp: SourceApp? {
    guard let app = NSWorkspace.shared.frontmostApplication,
      let bundleID = app.bundleIdentifier
    else { return nil }
    return SourceApp(bundleID: bundleID, name: app.localizedName)
  }
}
