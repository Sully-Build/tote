// The real global hotkeys: Carbon `RegisterEventHotKey`, which needs no
// macOS permission (DESIGN.md section 4). No test runs this, because it
// would register real global hotkeys; the manual checklist in
// slices/S8.md covers it.
import Carbon.HIToolbox

/// Marks Tote's hotkeys, so a press for another signature in the same
/// process is left alone. 'Tote' as a four-character code.
private let toteHotkeySignature: OSType = 0x546F_7465

/// Registers combos with Carbon and reports presses on the main thread.
/// Carbon sends hotkey events through the main run loop, which
/// `NSApplication` runs in the helper.
@MainActor public final class CarbonHotkeyRegistrar: HotkeyRegistrar {
  public var onPress: (@MainActor (UInt32) -> Void)?

  private var refs: [UInt32: EventHotKeyRef] = [:]
  private var handler: EventHandlerRef?

  public init() {}

  public func register(_ combo: HotkeyCombo, id: UInt32) -> HotkeyRegistration {
    guard installHandler() else { return .failed }
    var ref: EventHotKeyRef?
    let status = RegisterEventHotKey(
      combo.keyCode, combo.carbonModifiers,
      EventHotKeyID(signature: toteHotkeySignature, id: id), GetEventDispatcherTarget(), 0, &ref)
    if status == noErr, let ref {
      refs[id] = ref
      return .registered
    }
    return status == OSStatus(eventHotKeyExistsErr) ? .taken : .failed
  }

  public func unregister(id: UInt32) {
    if let ref = refs.removeValue(forKey: id) { UnregisterEventHotKey(ref) }
  }

  /// One handler for every hotkey, installed on first use. The registrar
  /// lives as long as the helper, so the unretained pointer stays valid.
  private func installHandler() -> Bool {
    if handler != nil { return true }
    var spec = EventTypeSpec(
      eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
    let status = InstallEventHandler(
      GetEventDispatcherTarget(),
      { _, event, userData in
        guard let event, let userData else { return OSStatus(eventNotHandledErr) }
        var hotkeyID = EventHotKeyID()
        let status = GetEventParameter(
          event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
          MemoryLayout<EventHotKeyID>.size, nil, &hotkeyID)
        guard status == noErr, hotkeyID.signature == toteHotkeySignature else {
          return OSStatus(eventNotHandledErr)
        }
        let registrar = Unmanaged<CarbonHotkeyRegistrar>.fromOpaque(userData)
          .takeUnretainedValue()
        let id = hotkeyID.id
        MainActor.assumeIsolated { registrar.onPress?(id) }
        return noErr
      }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), &handler)
    return status == noErr
  }
}
