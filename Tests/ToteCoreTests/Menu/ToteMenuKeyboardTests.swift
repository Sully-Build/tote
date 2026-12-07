import Testing

@testable import ToteCore

/// The menu keyboard (item R4a): arrows, Right and Left into and out of
/// submenus, Enter, Esc and type-to-jump, as pure steps on the menu state.
@Suite struct ToteMenuKeyboardTests {
  struct Row: Sendable, CustomTestStringConvertible {
    let name: String
    /// The highlighted row of each open level, root first.
    let start: [Int?]
    let keys: [ToteMenuKey]
    let end: [Int?]
    var outcome: ToteMenuOutcome<String> = .none
    var testDescription: String { name }
  }

  static let rows: [Row] = [
    Row(name: "Down with nothing lit lights the first item", start: [nil], keys: [.down], end: [0]),
    Row(name: "Down skips a separator", start: [0], keys: [.down], end: [2]),
    Row(name: "Down skips a disabled item", start: [4], keys: [.down], end: [6]),
    Row(name: "Down stops at the last item (no wrap)", start: [10], keys: [.down], end: [10]),
    Row(name: "Up with nothing lit lights the last item", start: [nil], keys: [.up], end: [10]),
    Row(name: "Up skips a separator", start: [2], keys: [.up], end: [0]),
    Row(name: "Up skips a disabled item", start: [6], keys: [.up], end: [4]),
    Row(name: "Up stops at the first item (no wrap)", start: [0], keys: [.up], end: [0]),
    Row(
      name: "Right on a submenu opens it at its first item", start: [2], keys: [.right],
      end: [2, 0]),
    Row(name: "Enter on a submenu opens it", start: [8], keys: [.enter], end: [8, 0]),
    Row(name: "Right on an item does nothing", start: [4], keys: [.right], end: [4]),
    Row(name: "Down moves in the open submenu", start: [8, 0], keys: [.down], end: [8, 1]),
    Row(name: "Down in a submenu skips its separator", start: [8, 1], keys: [.down], end: [8, 3]),
    Row(
      name: "Down in a submenu opened by hover lights its first", start: [2, nil], keys: [.down],
      end: [2, 0]),
    Row(name: "Left closes the submenu", start: [2, 1], keys: [.left], end: [2]),
    Row(name: "Left in the top level does nothing", start: [4], keys: [.left], end: [4]),
    Row(name: "Esc closes only the submenu", start: [8, 1], keys: [.escape], end: [8]),
    Row(
      name: "Esc in the top level closes the menu", start: [4], keys: [.escape], end: [4],
      outcome: .close),
    Row(
      name: "Enter picks the lit item", start: [4], keys: [.enter], end: [4], outcome: .pick("pin")),
    Row(
      name: "Enter picks in a submenu", start: [2, 1], keys: [.enter], end: [2, 1],
      outcome: .pick("upper")),
    Row(
      name: "Enter picks a destructive item like any other", start: [10], keys: [.enter],
      end: [10], outcome: .pick("delete")),
    Row(name: "Enter with nothing lit does nothing", start: [nil], keys: [.enter], end: [nil]),
    Row(name: "A letter lights the first match", start: [nil], keys: [.character("f")], end: [6]),
    Row(name: "A capital letter matches too", start: [nil], keys: [.character("F")], end: [6]),
    Row(
      name: "The same letter again goes to the next match, then wraps", start: [0],
      keys: [.character("p")], end: [2]),
    Row(name: "Next match after Paste As is Pin", start: [2], keys: [.character("p")], end: [4]),
    Row(
      name: "After the last match it wraps to the first", start: [4], keys: [.character("p")],
      end: [2]),
    Row(
      name: "A letter never lights a disabled item", start: [nil], keys: [.character("d")],
      end: [10]),
    Row(
      name: "A letter with no match changes nothing", start: [4], keys: [.character("z")], end: [4]),
    Row(
      name: "A letter works in the open submenu", start: [8, 0], keys: [.character("n")],
      end: [8, 3]),
    Row(
      name: "Into Categories and back out", start: [nil], keys: [.up, .up, .right, .down, .left],
      end: [8]),
  ]

  @Test(arguments: rows)
  func keys(row: Row) {
    var state = ToteMenuState(menu: ToteMenuFixtures.menu, highlights: row.start)
    var outcome: ToteMenuOutcome<String> = .none
    for key in row.keys {
      outcome = state.handle(key).outcome
    }
    #expect(state.highlights == row.end)
    #expect(outcome == row.outcome)
  }

  /// A menu opened from the keyboard (Ctrl+Return) lights its first item,
  /// so Enter right away does something visible; from the pointer it
  /// lights nothing, like a macOS menu.
  @Test func openedFromTheKeyboardTheFirstItemIsLit() {
    #expect(ToteMenuState(menu: ToteMenuFixtures.menu, fromKeyboard: true).highlights == [0])
    #expect(ToteMenuState(menu: ToteMenuFixtures.menu, fromKeyboard: false).highlights == [nil])
  }

  /// A menu whose first rows are a separator and a disabled item: the
  /// keyboard start skips them.
  @Test func theKeyboardStartSkipsRowsThatCannotBeLit() {
    let menu = ToteMenu<String>([
      .separator, .action("Off", "off", isEnabled: false), .action("On", "on"),
    ])
    #expect(ToteMenuState(menu: menu, fromKeyboard: true).highlights == [2])
  }

  /// A disabled submenu does not open from the keyboard.
  @Test func aDisabledSubmenuDoesNotOpen() {
    let menu = ToteMenu<String>([
      .action("A", "a"), .submenu("More", [.action("B", "b")], isEnabled: false),
    ])
    var state = ToteMenuState(menu: menu, highlights: [0])
    _ = state.handle(.down)
    #expect(state.highlights == [0])
  }

  /// A key stops a pending hover: the pointer must not open a submenu the
  /// keyboard has moved away from.
  @Test func aKeyCancelsThePendingHover() {
    var state = ToteMenuState(menu: ToteMenuFixtures.menu, highlights: [nil])
    state.setFrames([ToteMenuFixtures.rootFrame])
    let step = state.pointerMoved(
      to: ToteMenuFixtures.center(of: 2, in: ToteMenuFixtures.rootFrame))
    #expect(step.timer == .start(ToteMenuTiming.submenuDelay))
    #expect(state.handle(.down).timer == .cancel)
    #expect(state.hoverDelayElapsed().outcome == .none)
    #expect(state.highlights == [4])
  }
}

/// Shelf key presses to menu keys (Ctrl+Return opens; see `ShelfKeyMap`).
@Suite struct ToteMenuKeyTests {
  static let rows: [(ShelfKeyPress, ToteMenuKey?)] = [
    (ShelfKeyPress(.up), .up),
    (ShelfKeyPress(.down), .down),
    (ShelfKeyPress(.left), .left),
    (ShelfKeyPress(.right), .right),
    (ShelfKeyPress(.enter), .enter),
    (ShelfKeyPress(.space), .enter),
    (ShelfKeyPress(.escape), .escape),
    (ShelfKeyPress(.character("p")), .character("p")),
    (ShelfKeyPress(.character("P"), modifiers: .shift), .character("P")),
    (ShelfKeyPress(.character("c"), modifiers: .command), nil),
    (ShelfKeyPress(.tab), nil),
    (ShelfKeyPress(.deleteBackward), nil),
    (ShelfKeyPress(.down, modifiers: .command), nil),
  ]

  @Test(arguments: rows)
  func pressToKey(press: ShelfKeyPress, key: ToteMenuKey?) {
    #expect(ToteMenuKey(press) == key)
  }
}

/// User decision (FINAL): Ctrl+Return opens the card menu. Only that
/// combination: Return alone pastes, Command and Shift keep their meaning.
@Suite struct OpenCardMenuKeyTests {
  static let rows: [(ShelfKeyPress, Bool)] = [
    (ShelfKeyPress(.enter, modifiers: .control), true),
    (ShelfKeyPress(.enter), false),
    (ShelfKeyPress(.enter, modifiers: [.control, .shift]), false),
    (ShelfKeyPress(.enter, modifiers: .command), false),
    (ShelfKeyPress(.space, modifiers: .control), false),
    (ShelfKeyPress(.character("m"), modifiers: .control), false),
  ]

  @Test(arguments: rows)
  func controlReturn(press: ShelfKeyPress, opens: Bool) {
    #expect(ShelfKeyMap.opensCardMenu(press) == opens)
  }
}
