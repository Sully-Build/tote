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
  /// Clip count and pasteboard access come from the capture pipeline (W1).
  /// Without one (the store did not open) the count is 0 and
  /// `pasteboardAccess` is absent: this helper does not watch the clipboard.
  @MainActor static func live(
    paster: Paster, hotkeys: HotkeyController, pipeline: CapturePipeline?
  ) -> ToteProtocol.Status {
    let permissions = ToteProtocol.Permissions(
      accessibility: AXIsProcessTrusted() ? .granted : .notGranted,
      screenRecording: CGPreflightScreenCaptureAccess() ? .granted : .notGranted)
    var status =
      pipeline?.status(permissions: permissions)
      ?? ToteProtocol.Status(clipCount: 0, permissions: permissions)
    status.needsAccessibility = paster.needsAccessibility
    status.shortcuts = hotkeys.status
    return status
  }
}
