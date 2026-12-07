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
  public func openControlMenu(
    _ owner: ControlMenu.Owner, at anchor: ControlMenu.Anchor, fromKeyboard: Bool = false
  ) {
    closeCardMenu()
    closeControlMenu()
    guard let definition = definition(of: owner) else { return }
    controlMenu = ControlMenu(
      owner: owner, anchor: anchor,
      state: ToteMenuState(menu: definition, fromKeyboard: fromKeyboard))
  }

  public func closeControlMenu() {
    guard controlMenu != nil else { return }
    menuTimer?.cancel()
    menuTimer = nil
    controlMenu = nil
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

  /// A right click off every card: a category chip's menu at the pointer.
  /// Only category chips had a right-click menu.
  func rightClickChip(at point: CGPoint) -> Bool {
    guard case .category(let id, _) = hoveredChip else {
      closeControlMenu()
      return false
    }
    openControlMenu(.category(id), at: .point(point))
    return controlMenu != nil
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
