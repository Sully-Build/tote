import Foundation

/// What macOS reports for the app's general pasteboard access
/// (`NSPasteboard.AccessBehavior`, macOS 15.4 and later), as ToteCore sees
/// it, so the logic needs no AppKit and tests can drive every state.
///
/// No macOS enforces pasteboard privacy today: every Mac through 27.2 reports
/// `.alwaysAllow` (RESEARCH.md section 6). The other states exist so Tote
/// keeps working, without a storm of alerts, on the day Apple turns it on.
public enum PasteboardAccessBehavior: Equatable, Sendable, CaseIterable {
  /// The app has never shown an access alert, so it is not listed in System
  /// Settings > Privacy & Security > Paste from Other Apps. With enforcement
  /// on, the next programmatic read shows the alert.
  case `default`
  /// Each programmatic read shows an alert whose Allow lasts one copy. The
  /// app is listed in System Settings.
  case ask
  /// Reads are allowed without an alert. The app is listed in System
  /// Settings (or enforcement is off, which is every Mac today).
  case alwaysAllow
  /// Reads are denied without an alert. The app is listed in System Settings.
  case alwaysDeny
}

/// Whether Tote may read copies in the background: the state the host shows.
public enum PasteboardAccess: Equatable, Sendable {
  /// Copies are read and stored.
  case allowed
  /// Copies are not read. The user must pick Always Allow in System Settings
  /// > Privacy & Security > Paste from Other Apps.
  case needsAccess
  /// The user picked Always Deny. Copies are not read.
  case denied

  /// `.ask` counts as `needsAccess`, not `allowed`: its Allow lasts one copy,
  /// so a clipboard history would show an alert on every copy the user makes.
  public init(_ behavior: PasteboardAccessBehavior) {
    switch behavior {
    case .alwaysAllow: self = .allowed
    case .default, .ask: self = .needsAccess
    case .alwaysDeny: self = .denied
    }
  }
}

/// The access state and what it has cost, for the status the host shows
/// ("N copies not saved").
public struct PasteboardAccessStatus: Equatable, Sendable {
  public var access: PasteboardAccess
  /// Pasteboard changes the watcher saw but did not read because access was
  /// not allowed, since the watcher was made. It is not reset when access
  /// comes back: those copies are still lost.
  public var copiesNotSaved: Int

  public init(access: PasteboardAccess, copiesNotSaved: Int) {
    self.access = access
    self.copiesNotSaved = copiesNotSaved
  }
}
