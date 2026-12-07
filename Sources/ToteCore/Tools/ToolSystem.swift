import Foundation

/// A colour picked from the screen, in sRGB. Parts are 0 to 1 when the
/// colour fits sRGB; a wide-gamut pick can fall a little outside, and the
/// hex clamps it.
public struct PickedColor: Sendable, Equatable {
  public var red: Double
  public var green: Double
  public var blue: Double
  public var alpha: Double

  public init(red: Double, green: Double, blue: Double, alpha: Double = 1) {
    self.red = red
    self.green = green
    self.blue = blue
    self.alpha = alpha
  }
}

/// The system colour loupe (AGENTS.md rule 2). Production uses
/// `SystemColorSampler` (`NSColorSampler`, no permission needed); tests use
/// a fake, so no test opens the loupe.
@MainActor public protocol ColorSampler: AnyObject {
  /// Shows the loupe until the user clicks (the colour) or presses Esc
  /// (`nil`).
  func pickColor() async -> PickedColor?
}

/// The Screen Recording permission (AGENTS.md rule 2). Production uses
/// `SystemScreenRecordingAccess`; tests use a fake, so no test reads or asks
/// for the real permission.
@MainActor public protocol ScreenRecordingAccess: AnyObject {
  /// Reads the permission. Never shows a prompt.
  var isGranted: Bool { get }
  /// Asks macOS for the permission. macOS shows its prompt only the first
  /// time an app asks; after that this does nothing visible.
  func request()
  /// Opens System Settings at Privacy & Security > Screen Recording, where
  /// the user can turn it on after the one prompt is used up.
  func openSettings()
}

/// Lets the user select an area of the screen and captures it (AGENTS.md
/// rule 2). Production uses `SystemScreenAreaCapture`; tests use a fake, so
/// no test selects or captures the real screen.
@MainActor public protocol ScreenAreaCapture: AnyObject {
  /// The selected area as image bytes (PNG), or `nil` when the user
  /// cancelled the selection (Esc). Throws when the capture could not run.
  ///
  /// When its task is cancelled it must end the selection on screen and
  /// return soon (`nil` or `CancellationError`): `ShelfTools` cancels it at
  /// its time limit and waits for it to end.
  func captureArea() async throws -> Data?
  /// Ends a selection still on screen, now. The helper calls it as it
  /// exits, so a crosshair never outlives the helper with no owner.
  func stop()
}

/// Whether Tote has already asked macOS for Screen Recording. Kept across
/// launches: macOS shows its prompt only once, so a second ask would be a
/// click that does nothing.
@MainActor public protocol ScreenRecordingAskLedger: AnyObject {
  var hasAsked: Bool { get }
  func markAsked()
}

/// The ledger in the store's settings table, so it survives a restart and
/// belongs to the data dir (a new data dir is a new install).
@MainActor public final class StoreScreenRecordingAskLedger: ScreenRecordingAskLedger {
  static let key = "tools.screenRecordingAsked"
  private let store: ClipStore
  /// Kept in memory too, so a failed store write still opens Settings on
  /// the next click of this run instead of a second ask that shows nothing.
  private var askedThisRun = false

  public init(store: ClipStore) { self.store = store }

  /// A read error counts as "not asked" (unless asked in this run): the
  /// worst case is one more ask, which macOS turns into nothing.
  public var hasAsked: Bool {
    askedThisRun || (((try? store.setting(Bool.self, forKey: Self.key)) ?? nil) ?? false)
  }

  public func markAsked() {
    askedThisRun = true
    try? store.setSetting(true, forKey: Self.key)
  }
}
