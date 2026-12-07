import Testing

@testable import ToteCore

/// Stands in for Carbon's RegisterEventHotKey. Never registers a real
/// global hotkey.
@MainActor final class FakeHotkeyRegistrar: HotkeyRegistrar {
  enum Call: Equatable {
    case register(HotkeyCombo, id: UInt32)
    case unregister(id: UInt32)
  }
  var onPress: (@MainActor (UInt32) -> Void)?
  var calls: [Call] = []
  /// Combos another app holds, and combos that fail for another reason.
  var taken: Set<HotkeyCombo> = []
  var failing: Set<HotkeyCombo> = []
  private(set) var registered: [UInt32: HotkeyCombo] = [:]

  func register(_ combo: HotkeyCombo, id: UInt32) -> HotkeyRegistration {
    calls.append(.register(combo, id: id))
    if taken.contains(combo) { return .taken }
    if failing.contains(combo) { return .failed }
    registered[id] = combo
    return .registered
  }

  func unregister(id: UInt32) {
    calls.append(.unregister(id: id))
    registered[id] = nil
  }

  /// The user presses a combo: only a registered one reaches Tote.
  func press(_ combo: HotkeyCombo) {
    for (id, registeredCombo) in registered where registeredCombo == combo { onPress?(id) }
  }
}

@MainActor @Suite struct HotkeyControllerTests {
  typealias P = ToteProtocol
  static let ctrlCmd: UInt32 = 0x1100
  static let ctrlCmdV = HotkeyCombo(keyCode: 0x09, carbonModifiers: ctrlCmd)
  /// The default open shortcut (item R9): cmdKey | shiftKey.
  static let cmdShiftV = HotkeyCombo(keyCode: 0x09, carbonModifiers: 0x0300)
  static func ctrlCmdDigit(_ code: UInt32) -> HotkeyCombo {
    HotkeyCombo(keyCode: code, carbonModifiers: ctrlCmd)
  }

  final class Commands {
    var seen: [HotkeyCommand] = []
  }

  func makeController(_ registrar: FakeHotkeyRegistrar, _ commands: Commands) -> HotkeyController {
    HotkeyController(registrar: registrar) { commands.seen.append($0) }
  }

  @Test func nothingIsRegisteredBeforeApply() {
    let registrar = FakeHotkeyRegistrar()
    let controller = makeController(registrar, Commands())
    #expect(registrar.calls.isEmpty)
    #expect(controller.status == P.ShortcutsStatus(openNotch: .off, pasteRecent: .off))
  }

  @Test func theDefaultsRegisterElevenAndPressesBecomeCommands() {
    let registrar = FakeHotkeyRegistrar()
    let commands = Commands()
    let controller = makeController(registrar, commands)
    controller.apply(.defaults)
    #expect(registrar.registered.count == 11)
    #expect(controller.status == P.ShortcutsStatus(openNotch: .on, pasteRecent: .on))

    registrar.press(Self.cmdShiftV)
    registrar.press(Self.ctrlCmdV)  // not a default: nothing
    registrar.press(Self.ctrlCmdDigit(0x12))  // 1
    registrar.press(Self.ctrlCmdDigit(0x1D))  // 0
    registrar.press(Self.ctrlCmdDigit(0x17))  // 5
    #expect(
      commands.seen == [
        .openNotch, .pasteRecent(index: 0), .pasteRecent(index: 9), .pasteRecent(index: 4),
      ])
  }

  /// Another app holds Cmd+Shift+V: status says clash, the digits still work.
  @Test func aTakenComboIsAClashAndTheRestStillWork() {
    let registrar = FakeHotkeyRegistrar()
    registrar.taken = [Self.cmdShiftV]
    let commands = Commands()
    let controller = makeController(registrar, commands)
    controller.apply(.defaults)
    #expect(controller.status == P.ShortcutsStatus(openNotch: .clash, pasteRecent: .on))
    registrar.press(Self.ctrlCmdDigit(0x13))
    #expect(commands.seen == [.pasteRecent(index: 1)])
  }

  /// A host that sets its own open shortcut wins: Cmd+Shift+V is free
  /// again, and a clash is judged on the host's combo, not the default.
  @Test func aHostShortcutReplacesTheDefault() {
    let registrar = FakeHotkeyRegistrar()
    registrar.taken = [Self.cmdShiftV]
    let commands = Commands()
    let controller = makeController(registrar, commands)
    controller.apply(.defaults)
    #expect(controller.status.openNotch == .clash)
    controller.apply(P.Shortcuts(openNotch: .init(key: .v, modifiers: [.control, .command])))
    #expect(controller.status.openNotch == .on)
    #expect(!registrar.registered.values.contains(Self.cmdShiftV))
    registrar.press(Self.ctrlCmdV)
    #expect(commands.seen == [.openNotch])
  }

  /// One digit taken: pasteRecent reports a clash; the other nine work.
  @Test func oneTakenDigitIsAClashForTheDigits() {
    let registrar = FakeHotkeyRegistrar()
    registrar.taken = [Self.ctrlCmdDigit(0x14)]  // 3
    let commands = Commands()
    let controller = makeController(registrar, commands)
    controller.apply(.defaults)
    #expect(controller.status == P.ShortcutsStatus(openNotch: .on, pasteRecent: .clash))
    #expect(registrar.registered.count == 10)
    registrar.press(Self.ctrlCmdDigit(0x12))
    #expect(commands.seen == [.pasteRecent(index: 0)])
  }

  /// Any other registration error also leaves the shortcut doing nothing,
  /// so the host hears about it the same way.
  @Test func anyOtherFailureIsReportedAsAClash() {
    let registrar = FakeHotkeyRegistrar()
    registrar.failing = [Self.cmdShiftV]
    let controller = makeController(registrar, Commands())
    controller.apply(.defaults)
    #expect(controller.status.openNotch == .clash)
  }

  @Test func turningShortcutsOffUnregistersThem() {
    let registrar = FakeHotkeyRegistrar()
    let commands = Commands()
    let controller = makeController(registrar, commands)
    controller.apply(.defaults)
    controller.apply(P.Shortcuts())
    #expect(registrar.registered.isEmpty)
    #expect(controller.status == P.ShortcutsStatus(openNotch: .off, pasteRecent: .off))
    registrar.press(Self.cmdShiftV)
    #expect(commands.seen.isEmpty)
  }

  /// The helper applies the shortcuts on every settings change (pause,
  /// retention ...). Re-registering unchanged shortcuts would leave a short
  /// gap where a press is lost, so nothing is touched.
  @Test func applyingTheSameShortcutsAgainTouchesNothing() {
    let registrar = FakeHotkeyRegistrar()
    let controller = makeController(registrar, Commands())
    controller.apply(.defaults)
    let calls = registrar.calls.count
    controller.apply(.defaults)
    #expect(registrar.calls.count == calls)
  }

  /// A new combo: the old one is released first, so the user's old combo
  /// goes back to other apps, and the new one works.
  @Test func changingAShortcutReleasesTheOldComboFirst() {
    let registrar = FakeHotkeyRegistrar()
    let commands = Commands()
    let controller = makeController(registrar, commands)
    controller.apply(P.Shortcuts(openNotch: .init(key: .v, modifiers: [.control, .command])))
    registrar.calls = []
    controller.apply(P.Shortcuts(openNotch: .init(key: .k, modifiers: [.option])))
    let k = HotkeyCombo(keyCode: 0x28, carbonModifiers: 0x0800)
    #expect(registrar.calls.count == 2)
    guard case .unregister = registrar.calls.first else {
      Issue.record("expected unregister first, got \(registrar.calls)")
      return
    }
    #expect(Array(registrar.registered.values) == [k])
    registrar.press(Self.ctrlCmdV)
    registrar.press(k)
    #expect(commands.seen == [.openNotch])
  }

  /// A clash is tried again when the settings change, so a user who picks a
  /// free combo gets a working shortcut.
  @Test func aClashClearsWhenTheUserPicksAFreeCombo() {
    let registrar = FakeHotkeyRegistrar()
    registrar.taken = [Self.ctrlCmdV]
    let controller = makeController(registrar, Commands())
    controller.apply(.defaults)
    controller.apply(
      P.Shortcuts(
        openNotch: .init(key: .b, modifiers: [.control, .command]),
        pasteRecent: .init(modifiers: [.control, .command])))
    #expect(controller.status == P.ShortcutsStatus(openNotch: .on, pasteRecent: .on))
  }

  @Test func stopReleasesEverything() {
    let registrar = FakeHotkeyRegistrar()
    let controller = makeController(registrar, Commands())
    controller.apply(.defaults)
    controller.stop()
    #expect(registrar.registered.isEmpty)
    #expect(controller.status == P.ShortcutsStatus(openNotch: .off, pasteRecent: .off))
    // After stop, the same shortcuts can be applied again.
    controller.apply(.defaults)
    #expect(registrar.registered.count == 11)
  }

  @Test func aPressWithAnUnknownIdIsIgnored() {
    let registrar = FakeHotkeyRegistrar()
    let commands = Commands()
    let controller = makeController(registrar, commands)
    controller.apply(.defaults)
    registrar.onPress?(9_999)
    #expect(commands.seen.isEmpty)
  }
}
