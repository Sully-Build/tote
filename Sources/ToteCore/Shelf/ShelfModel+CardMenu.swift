import CoreGraphics

extension ShelfCardMenu {
  /// What a pick in the card menu runs. Each case is one `ShelfModel` call
  /// the native menu ran before item R4a (`ShelfModel.perform(_:on:)`), so
  /// Tote's own menu cannot do anything the old one did not.
  public enum Command: Sendable, Equatable {
    /// A host action, Pin, Favorite or Delete (R6): `ShelfModel.choose`.
    case item(Item)
    /// "Paste As": `ShelfModel.paste(_:as:)`.
    case paste(PasteVariant)
    /// A category in "Categories": `ShelfModel.toggle(category:for:)`.
    case category(ClipCategory.ID)
    /// "New Category…": `ShelfModel.newCategory(adding:)`.
    case newCategory
  }

  /// `items` as Tote's menu: the one card menu definition (S16), drawn by
  /// the black menu (R4a). The switch has no default, so an entry added to
  /// `Item` (R6's Delete) does not build until it has a row here.
  public var toteMenu: ToteMenu<Command> {
    ToteMenu(
      items.map { item in
        switch item {
        case .host(let action):
          .action(action.label, .item(item))
        case .pin(let title), .favourite(let title):
          .action(title, .item(item))
        case .divider:
          .separator
        case .pasteAs:
          .submenu(
            "Paste As", pasteOptions.map { .action($0.title, .paste($0.variant)) })
        case .categories:
          .submenu(
            "Categories",
            categories.map { .action($0.name, .category($0.id), isChecked: $0.isMember) }
              + (categories.isEmpty ? [] : [.separator])
              + [.action("New Category…", .newCategory)])
        case .delete(let title):
          // Last, in a group of its own (R6), drawn as destructive.
          .action(title, .item(item), role: .destructive)
        }
      })
  }
}

/// Where the card menu opens.
public enum CardMenuAnchor: Sendable, Equatable {
  /// A right click: at the pointer, in screen coordinates.
  case point(CGPoint)
  /// The card's three-dot button (a click on it, or Ctrl+Return on the
  /// selected card). The view finds the button on screen.
  case moreButton
}

/// The open card menu: whose it is, where it opens, and its state.
public struct CardMenu: Sendable, Equatable {
  public let clipID: Clip.ID
  public let anchor: CardMenuAnchor
  public internal(set) var state: ToteMenuState<ShelfCardMenu.Command>
}

/// The card menu in Tote's own black menu (item R4a): opened by a right
/// click, the three dots or Ctrl+Return, driven by keys and the pointer,
/// and closed by a pick, Esc, a click outside or the shelf closing.
extension ShelfModel {
  /// Opens `id`'s menu, replacing any open one. Not while the editor or
  /// the notice covers the cards: no card is there to have a menu.
  ///
  /// `pressedAt`: the menu opens on a mouse press that is still down, at
  /// that screen point (item R7). Its release may then pick, after a hold
  /// or a drag (`ToteMenuState.pointerUp(at:)`). `nil` for the keyboard
  /// and VoiceOver.
  public func openCardMenu(
    for id: Clip.ID, at anchor: CardMenuAnchor, fromKeyboard: Bool = false,
    pressedAt press: CGPoint? = nil
  ) {
    closeCardMenu()
    closeControlMenu()
    guard editor == nil, notice == nil, let definition = menu(for: id) else { return }
    let menu = CardMenu(
      clipID: id, anchor: anchor,
      state: ToteMenuState(menu: definition.toteMenu, fromKeyboard: fromKeyboard))
    cardMenu = menu
    if let press { step { $0.beginOpeningPress(at: press) } }
  }

  /// A right click (or Control-click) in the shelf at `point`: opens the
  /// menu of the card under the pointer (the hovered one), on the press
  /// (R7: hold, drag, release). Returns whether it did; a right click
  /// off every card opens the hovered category chip's menu (R4b);
  /// anywhere else it goes on to what is there.
  @discardableResult
  public func rightClick(at point: CGPoint) -> Bool {
    guard let hovered else {
      closeCardMenu()
      return rightClickChip(at: point)
    }
    openCardMenu(for: hovered, at: .point(point), pressedAt: point)
    return cardMenu != nil
  }

  /// The button went down on a card's three dots (item R7): the menu
  /// opens on the press, not the release, so the button can be held and
  /// dragged onto a row. A quick click still just opens it. Only while
  /// the dots show (R3, `showsMoreButton`); returns whether it opened.
  @discardableResult
  ///
  /// A second press on the dots whose menu that same press closed is taken
  /// and opens nothing, so the dots close their menu as a macOS pull-down
  /// button does (R4b review 1).
  public func pressMoreButton(on id: Clip.ID, at point: CGPoint) -> Bool {
    if takesClosingPress(on: .moreButton(id)) { return true }
    guard showsMoreButton(on: id) else { return false }
    openCardMenu(for: id, at: .moreButton, pressedAt: point)
    return cardMenu != nil
  }

  public func closeCardMenu() {
    menuTimer?.cancel()
    menuTimer = nil
    menuPressTimer?.cancel()
    menuPressTimer = nil
    if cardMenu != nil { cardMenu = nil }
  }

  /// A key, before any text field or the card row sees it. While the menu
  /// is open it takes every key (Esc closes only the menu, never the shelf;
  /// letters jump in the menu, not into the search). With no menu open,
  /// Ctrl+Return opens the selected card's menu (user decision, FINAL);
  /// every other key goes on.
  @discardableResult
  public func handleBeforeText(_ press: ShelfKeyPress) -> Bool {
    if controlMenu != nil { return handleControlMenuKey(press) }
    if let cardMenu {
      guard let key = ToteMenuKey(press) else { return true }
      var state = cardMenu.state
      let step = state.handle(key)
      apply(step, to: state, of: cardMenu)
      return true
    }
    guard ShelfKeyMap.opensCardMenu(press), let selection else { return false }
    openCardMenu(for: selection, at: .moreButton, fromKeyboard: true)
    return cardMenu != nil
  }

  // MARK: - Pointer (screen coordinates)

  public func menuPointerMoved(to point: CGPoint) {
    if stepControlMenu({ $0.pointerMoved(to: point) }) { return }
    step { $0.pointerMoved(to: point) }
  }

  public func menuPointerDown(at point: CGPoint) {
    let button = openMenuButton
    defer { notePress(closing: button) }
    if stepControlMenu({ $0.pointerDown(at: point) }) { return }
    step { $0.pointerDown(at: point) }
  }

  public func menuPointerUp(at point: CGPoint) {
    if stepControlMenu({ $0.pointerUp(at: point) }) { return }
    step { $0.pointerUp(at: point) }
  }

  /// VoiceOver pressed a row.
  public func activateMenuRow(level: Int, row: Int) {
    if stepControlMenu({ $0.activate(level: level, row: row) }) { return }
    step { $0.activate(level: level, row: row) }
  }

  /// Where the view put each open level, root first.
  public func setCardMenuFrames(_ frames: [CGRect]) {
    guard var menu = cardMenu, menu.state.frames != frames else { return }
    menu.state.setFrames(frames)
    cardMenu = menu
  }

  // MARK: - Picks

  /// Runs a pick: exactly the call the native card menu made for it.
  public func perform(_ command: ShelfCardMenu.Command, on id: Clip.ID) {
    switch command {
    case .item(let item): choose(item, on: id)
    case .paste(let variant): paste(id, as: variant)
    case .category(let category): toggle(category: category, for: id)
    case .newCategory: newCategory(adding: id)
    }
  }

  // MARK: - Steps

  private func step(
    _ change: (inout ToteMenuState<ShelfCardMenu.Command>) -> ToteMenuStep<ShelfCardMenu.Command>
  ) {
    guard let cardMenu else { return }
    var state = cardMenu.state
    let step = change(&state)
    apply(step, to: state, of: cardMenu)
  }

  private func apply(
    _ step: ToteMenuStep<ShelfCardMenu.Command>, to state: ToteMenuState<ShelfCardMenu.Command>,
    of menu: CardMenu
  ) {
    switch step.outcome {
    case .pick(let command):
      // Closed first, so a pick that opens something (the editor) or
      // pastes finds no menu in the way.
      closeCardMenu()
      perform(command, on: menu.clipID)
      return
    case .close:
      closeCardMenu()
      return
    case .none:
      break
    }
    if state != menu.state { cardMenu?.state = state }
    switch step.timer {
    case .start(let delay):
      menuTimer?.cancel()
      menuTimer = menuScheduler.schedule(after: delay) { [weak self] in
        self?.menuTimer = nil
        self?.step { $0.hoverDelayElapsed() }
      }
    case .cancel:
      menuTimer?.cancel()
      menuTimer = nil
    case nil:
      break
    }
    switch step.pressTimer {
    case .start(let delay):
      menuPressTimer?.cancel()
      menuPressTimer = menuScheduler.schedule(after: delay) { [weak self] in
        self?.menuPressTimer = nil
        self?.step { $0.openingPressHeld() }
      }
    case .cancel:
      menuPressTimer?.cancel()
      menuPressTimer = nil
    case nil:
      break
    }
  }
}
