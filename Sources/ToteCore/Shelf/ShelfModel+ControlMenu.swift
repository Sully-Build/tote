import CoreGraphics

/// The chips' and the preview's menus on Tote's own menu (item R4b). They
/// share the card menu's keys, pointer and timer (`handleBeforeText`,
/// `menuPointer…`, `activateMenuRow` look here first), and close the same
/// way: a pick, Esc, a press outside, or the shelf closing.
extension ShelfModel {
  /// The open menu, card or control, for the view.
  public var openMenu: OpenMenu? {
    if let cardMenu { return .card(cardMenu) }
    if let controlMenu { return .control(controlMenu) }
    return nil
  }

  /// Opens `owner`'s menu, replacing any open menu. Opens nothing when its
  /// control does nothing now (a gone category; a preview button for a
  /// clip the preview no longer shows, or that is off).
  ///
  /// `pressedAt`: the menu opens on a mouse press that is still down, at
  /// that screen point, so its release may pick after a hold or a drag
  /// (item R7's rule). `nil` for the keyboard and VoiceOver.
  public func openControlMenu(
    _ owner: ControlMenu.Owner, at anchor: ControlMenu.Anchor, fromKeyboard: Bool = false,
    pressedAt press: CGPoint? = nil
  ) {
    closeCardMenu()
    closeControlMenu()
    guard let definition = definition(of: owner) else { return }
    controlMenu = ControlMenu(
      owner: owner, anchor: anchor,
      state: ToteMenuState(menu: definition, fromKeyboard: fromKeyboard))
    if let press { stepControlMenu { $0.beginOpeningPress(at: press) } }
  }

  /// The button went down on a control with a press menu (the types chip,
  /// a preview button): its menu opens on the press, under the control, so
  /// the button can be held and dragged onto a row (R7). Returns whether
  /// the press was taken: it opened the menu, or it was the second press
  /// on the button whose menu that same press closed (a pull-down closes,
  /// R4b review 1). A category chip's left press filters, so it is never
  /// taken here; nor is a press on a control that does nothing now.
  @discardableResult
  public func pressControl(_ owner: ControlMenu.Owner, at point: CGPoint) -> Bool {
    if takesClosingPress(on: .control(owner)) { return true }
    if case .category = owner { return false }
    openControlMenu(owner, at: .control, pressedAt: point)
    return controlMenu != nil
  }

  public func closeControlMenu() {
    guard controlMenu != nil else { return }
    menuTimer?.cancel()
    menuTimer = nil
    menuPressTimer?.cancel()
    menuPressTimer = nil
    controlMenu = nil
  }

  /// The button that opened the open menu, which draws lit while the menu
  /// is open. `nil` for a menu opened at the pointer (a right click).
  public var openMenuButton: MenuButton? {
    if let cardMenu {
      return cardMenu.anchor == .moreButton ? .moreButton(cardMenu.clipID) : nil
    }
    if let controlMenu, controlMenu.anchor == .control {
      return .control(controlMenu.owner)
    }
    return nil
  }

  /// Whether `button` draws lit: its menu is open.
  public func isMenuOpen(from button: MenuButton) -> Bool {
    openMenuButton == button
  }

  /// The pointer entered (`inside`) or left a chip. A late "left" for a
  /// chip the pointer already left does not clear the chip it is on now.
  public func hoverChip(_ chip: ShelfChip, inside: Bool) {
    if inside {
      hoveredChip = chip
    } else if hoveredChip == chip {
      hoveredChip = nil
    }
  }

  /// Where the view put each open level of the open menu, root first.
  public func setOpenMenuFrames(_ frames: [CGRect]) {
    if cardMenu != nil { return setCardMenuFrames(frames) }
    guard var menu = controlMenu, menu.state.frames != frames else { return }
    menu.state.setFrames(frames)
    controlMenu = menu
  }

  /// Runs a pick: exactly the call the native menu's button made.
  public func perform(_ command: ControlMenu.Command) {
    switch command {
    case .kind(let kind): pick(kind: kind)
    case .editCategory(let id): editCategory(id)
    case .deleteCategory(let id): deleteCategory(id)
    case .host(let action, let clip): pick(action, on: clip)
    case .previewCategory(let category, let clip):
      // The preview acts on the clip it shows; a pick made for another
      // clip must not land on this one.
      guard preview.state?.id == clip else { return }
      preview.toggleCategory(category)
    }
  }

  // MARK: - Internal

  /// A right click off every card: a category chip's menu at the pointer,
  /// on the press (R7). Only category chips had a right-click menu.
  func rightClickChip(at point: CGPoint) -> Bool {
    guard case .category(let id, _) = hoveredChip else {
      closeControlMenu()
      return false
    }
    openControlMenu(.category(id), at: .point(point), pressedAt: point)
    return controlMenu != nil
  }

  /// A press went down (the monitors see it before the press reaches a
  /// panel). Forgets the button an earlier press closed, and remembers the
  /// button whose menu this press closes, so the same press on that button
  /// opens nothing (`takesClosingPress`).
  func notePress(closing button: MenuButton?) {
    menuClosedByPress = openMenu == nil ? button : nil
  }

  /// This press closed `button`'s own menu: take it, open nothing.
  func takesClosingPress(on button: MenuButton) -> Bool {
    guard menuClosedByPress == button else { return false }
    menuClosedByPress = nil
    return true
  }

  /// The open control menu takes every key, as the card menu does; Esc
  /// closes only the menu.
  func handleControlMenuKey(_ press: ShelfKeyPress) -> Bool {
    if let key = ToteMenuKey(press) {
      stepControlMenu { $0.handle(key) }
    }
    return true
  }

  /// Steps the open control menu. Returns `false` when none is open, so the
  /// caller steps the card menu instead.
  @discardableResult
  func stepControlMenu(
    _ change: (inout ToteMenuState<ControlMenu.Command>) -> ToteMenuStep<ControlMenu.Command>
  ) -> Bool {
    guard let menu = controlMenu else { return false }
    var state = menu.state
    let step = change(&state)
    switch step.outcome {
    case .pick(let command):
      // Closed first, so a pick that opens the editor finds no menu.
      closeControlMenu()
      perform(command)
      return true
    case .close:
      closeControlMenu()
      return true
    case .none:
      break
    }
    if state != menu.state { controlMenu?.state = state }
    switch step.timer {
    case .start(let delay):
      menuTimer?.cancel()
      menuTimer = menuScheduler.schedule(after: delay) { [weak self] in
        self?.menuTimer = nil
        self?.stepControlMenu { $0.hoverDelayElapsed() }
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
        self?.stepControlMenu { $0.openingPressHeld() }
      }
    case .cancel:
      menuPressTimer?.cancel()
      menuPressTimer = nil
    case nil:
      break
    }
    return true
  }

  /// Closes a menu whose control is gone: a category deleted, or the
  /// preview moved to another clip or closed.
  func closeStaleControlMenu() {
    guard let owner = controlMenu?.owner else { return }
    let stays: Bool
    switch owner {
    case .types: stays = true
    case .category(let id): stays = categories.contains { $0.id == id }
    case .previewActions(let clip), .previewCategories(let clip):
      stays = preview.state?.id == clip
    }
    if !stays { closeControlMenu() }
  }

  private func definition(of owner: ControlMenu.Owner) -> ToteMenu<ControlMenu.Command>? {
    switch owner {
    case .types:
      if case .kind(let kind) = filter { return ControlMenu.types(checking: kind) }
      return ControlMenu.types
    case .category(let id):
      guard categories.contains(where: { $0.id == id }) else { return nil }
      return ControlMenu.category(id)
    case .previewActions(let clip):
      let more = PreviewHostActions.more(actions(for: clip))
      guard preview.state?.id == clip, !more.isEmpty else { return nil }
      return ControlMenu.previewActions(more, on: clip)
    case .previewCategories(let clip):
      guard let state = preview.state, state.id == clip, state.canMoveToCategory else {
        return nil
      }
      return ControlMenu.previewCategories(state)
    }
  }
}
