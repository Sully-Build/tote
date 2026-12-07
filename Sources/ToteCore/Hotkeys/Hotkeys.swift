import Carbon.HIToolbox

/// A key combination as Carbon's `RegisterEventHotKey` takes it.
public struct HotkeyCombo: Hashable, Sendable {
  /// A virtual key code (`kVK_ANSI_*`): a place on the keyboard, not a
  /// letter.
  public var keyCode: UInt32
  /// Carbon modifier flags (`cmdKey`, `controlKey`, ...).
  public var carbonModifiers: UInt32

  public init(keyCode: UInt32, carbonModifiers: UInt32) {
    self.keyCode = keyCode
    self.carbonModifiers = carbonModifiers
  }
}

/// What a global shortcut asks Tote to do.
public enum HotkeyCommand: Hashable, Sendable {
  /// Cmd+Shift+V by default. Opens only; it never closes an open shelf.
  case openNotch
  /// Ctrl+Cmd+digit by default. Index 0 is the newest clip.
  case pasteRecent(index: Int)
}

/// The answer to one registration.
public enum HotkeyRegistration: Sendable {
  case registered
  /// Another app already holds this combination (`eventHotKeyExistsErr`).
  case taken
  case failed
}

/// Global hotkey registration (AGENTS.md rule 2). The real one is
/// `CarbonHotkeyRegistrar`; tests use a fake and register nothing.
@MainActor public protocol HotkeyRegistrar: AnyObject {
  /// Called with the id of a registered combo when the user presses it.
  var onPress: (@MainActor (UInt32) -> Void)? { get set }
  func register(_ combo: HotkeyCombo, id: UInt32) -> HotkeyRegistration
  func unregister(id: UInt32)
}

/// Shortcut settings to Carbon key combinations.
public enum HotkeyPlan {
  private static let letterCodes: [ToteProtocol.HotkeyKey: Int] = [
    .a: kVK_ANSI_A, .b: kVK_ANSI_B, .c: kVK_ANSI_C, .d: kVK_ANSI_D, .e: kVK_ANSI_E,
    .f: kVK_ANSI_F, .g: kVK_ANSI_G, .h: kVK_ANSI_H, .i: kVK_ANSI_I, .j: kVK_ANSI_J,
    .k: kVK_ANSI_K, .l: kVK_ANSI_L, .m: kVK_ANSI_M, .n: kVK_ANSI_N, .o: kVK_ANSI_O,
    .p: kVK_ANSI_P, .q: kVK_ANSI_Q, .r: kVK_ANSI_R, .s: kVK_ANSI_S, .t: kVK_ANSI_T,
    .u: kVK_ANSI_U, .v: kVK_ANSI_V, .w: kVK_ANSI_W, .x: kVK_ANSI_X, .y: kVK_ANSI_Y,
    .z: kVK_ANSI_Z,
  ]

  /// Digit keys in paste order: 1 pastes the newest clip, 0 the tenth, the
  /// order they sit on the keyboard. S10's `^⌘N` badges must use the same
  /// order, or a badge would promise a clip the key does not paste.
  private static let digitCodesByIndex: [Int] = [
    kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_ANSI_4, kVK_ANSI_5, kVK_ANSI_6, kVK_ANSI_7,
    kVK_ANSI_8, kVK_ANSI_9, kVK_ANSI_0,
  ]

  public static func keyCode(for key: ToteProtocol.HotkeyKey) -> UInt32 {
    // The table covers every case (HotkeyPlanTests.everyLetterIsInTheTable).
    UInt32(letterCodes[key] ?? 0)
  }

  /// 1 → 0 (newest) ... 9 → 8, 0 → 9.
  public static func recentIndex(forDigit digit: Int) -> Int {
    digit == 0 ? 9 : digit - 1
  }

  public static func digitKeyCode(forRecentIndex index: Int) -> UInt32 {
    UInt32(digitCodesByIndex[index])
  }

  public static func carbonModifiers(for modifiers: [ToteProtocol.HotkeyModifier]) -> UInt32 {
    Set(modifiers).reduce(0) { flags, modifier in
      let flag =
        switch modifier {
        case .command: cmdKey
        case .control: controlKey
        case .option: optionKey
        case .shift: shiftKey
        }
      return flags | UInt32(flag)
    }
  }

  /// Every combo the shortcuts ask for. A shortcut that is absent is off.
  public static func bindings(for shortcuts: ToteProtocol.Shortcuts) -> [HotkeyCommand: HotkeyCombo]
  {
    var bindings: [HotkeyCommand: HotkeyCombo] = [:]
    if let open = shortcuts.openNotch {
      bindings[.openNotch] = HotkeyCombo(
        keyCode: keyCode(for: open.key), carbonModifiers: carbonModifiers(for: open.modifiers))
    }
    if let recent = shortcuts.pasteRecent {
      let flags = carbonModifiers(for: recent.modifiers)
      for index in digitCodesByIndex.indices {
        bindings[.pasteRecent(index: index)] = HotkeyCombo(
          keyCode: digitKeyCode(forRecentIndex: index), carbonModifiers: flags)
      }
    }
    return bindings
  }
}

/// Keeps Tote's global shortcuts registered as the settings say, turns
/// presses into commands, and reports each shortcut's state for status.
@MainActor public final class HotkeyController {
  public private(set) var status = ToteProtocol.ShortcutsStatus(openNotch: .off, pasteRecent: .off)

  private let registrar: any HotkeyRegistrar
  private let onCommand: @MainActor (HotkeyCommand) -> Void
  private var applied: ToteProtocol.Shortcuts?
  /// Registered ids and what they do.
  private var commands: [UInt32: HotkeyCommand] = [:]
  private var nextID: UInt32 = 1

  public init(
    registrar: any HotkeyRegistrar, onCommand: @escaping @MainActor (HotkeyCommand) -> Void
  ) {
    self.registrar = registrar
    self.onCommand = onCommand
    registrar.onPress = { [weak self] id in
      guard let self, let command = self.commands[id] else { return }
      self.onCommand(command)
    }
  }

  /// Registers what `shortcuts` asks for. Unchanged shortcuts touch
  /// nothing: the helper calls this on every settings change, and
  /// re-registering would drop a press made in the gap. A clash is tried
  /// again only when the shortcuts change.
  public func apply(_ shortcuts: ToteProtocol.Shortcuts) {
    guard shortcuts != applied else { return }
    releaseAll()
    applied = shortcuts

    var failed: Set<HotkeyCommand> = []
    // Sorted, so ids and the order of registration do not depend on
    // dictionary order.
    let bindings = HotkeyPlan.bindings(for: shortcuts).sorted { order($0.key) < order($1.key) }
    for (command, combo) in bindings {
      let id = nextID
      nextID += 1
      if registrar.register(combo, id: id) == .registered {
        commands[id] = command
      } else {
        failed.insert(command)
      }
    }
    status = ToteProtocol.ShortcutsStatus(
      openNotch: state(on: shortcuts.openNotch != nil, clash: failed.contains(.openNotch)),
      pasteRecent: state(
        on: shortcuts.pasteRecent != nil,
        clash: failed.contains { if case .pasteRecent = $0 { true } else { false } }))
  }

  /// Releases every shortcut (the helper is quitting).
  public func stop() {
    releaseAll()
    applied = nil
    status = ToteProtocol.ShortcutsStatus(openNotch: .off, pasteRecent: .off)
  }

  private func releaseAll() {
    for id in commands.keys.sorted() { registrar.unregister(id: id) }
    commands = [:]
  }

  private func state(on: Bool, clash: Bool) -> ToteProtocol.ShortcutState {
    on ? (clash ? .clash : .on) : .off
  }

  private func order(_ command: HotkeyCommand) -> Int {
    switch command {
    case .openNotch: -1
    case .pasteRecent(let index): index
    }
  }
}
