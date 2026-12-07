import ApplicationServices
import CoreGraphics
import ToteCore

/// The status the helper reports to the host.
enum HelperStatus {
  /// `--headless`: reads nothing from the system.
  static let headless = ToteProtocol.Status(
    clipCount: 0,
    permissions: ToteProtocol.Permissions(accessibility: .notGranted, screenRecording: .notGranted))

  /// Reads the permissions without asking for them: `AXIsProcessTrusted`
  /// and `CGPreflightScreenCaptureAccess` never show a prompt (asking is
  /// S8's and S15's job, on a user action).
  ///
  /// The clip count stays 0 until S2's store is connected here.
  @MainActor static func live(paster: Paster, hotkeys: HotkeyController) -> ToteProtocol.Status {
    ToteProtocol.Status(
      needsAccessibility: paster.needsAccessibility,
      shortcuts: hotkeys.status,
      clipCount: 0,
      permissions: ToteProtocol.Permissions(
        accessibility: AXIsProcessTrusted() ? .granted : .notGranted,
        screenRecording: CGPreflightScreenCaptureAccess() ? .granted : .notGranted))
  }
}
