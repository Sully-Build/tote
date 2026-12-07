import ToteCore
import ToteUI

/// The real notch windows, as `HelperAssembly` sees them.
extension NotchWindowController: HelperNotch {
  public func closeAfterPaste() { model.didPaste() }

  public func update(screens: [ToteProtocol.ScreenSetting]) {
    update(settings: NotchScreenSettings(screens: screens))
  }
}

/// The helper's stdout, as `HelperAssembly` sees it.
extension StdioHost: HelperMessageSink {}
