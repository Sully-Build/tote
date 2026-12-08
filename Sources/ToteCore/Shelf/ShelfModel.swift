import Foundation
import Observation

/// What a click on a card does (DESIGN.md decision 24). The host sends it in
/// settings (`ToteProtocol.ClickAction`); W1 maps one to the other.
public enum ShelfClickAction: Sendable, Hashable {
  case paste, copy
}

public struct ShelfSettings: Sendable, Hashable {
  public var clickAction: ShelfClickAction
  /// Accessibility is granted, so Tote can paste into the app in front.
  /// Without it, Enter and a paste click copy instead (DESIGN.md
  /// decision 15).
  public var canPaste: Bool

  public init(clickAction: ShelfClickAction = .paste, canPaste: Bool = true) {
    self.clickAction = clickAction
    self.canPaste = canPaste
  }

  /// The host's click setting. `canPaste` stays on: the paster copies
  /// instead when Accessibility is missing, and asks for it on the first
  /// paste (DESIGN.md section 6), which a copy-only shelf would never do.
  public init(_ settings: ToteProtocol.Settings) {
    self.init(clickAction: settings.clickAction == .copy ? .copy : .paste, canPaste: true)
  }
}

/// The shelf's buttons in row 1 (DESIGN.md section 3).
public enum ShelfTool: Sendable, Hashable, CaseIterable {
  /// Calls the host app (decision 17): the host's `quick-note` action on
  /// the selected clip (S16). Never sent as `.tool`.
  case quickNote
  /// Select a screen area and OCR it (S15).
  case textCapture
  /// S15.
  case colorPicker
  /// Switch between the shelf and the expanded view (S12). The shelf
  /// handles it itself (`ShelfModel.size`); it never reaches `onAction`.
  case expand
}

/// What the shelf asks the rest of the helper to do. The shelf never
/// writes the clipboard or sends keys itself: S8 pastes and copies, and
/// closes the notch after a paste (`NotchModel.didPaste`).
public enum ShelfAction: Sendable, Hashable {
  /// `as` is the card menu's "Paste As" pick (audit finding 2); every
  /// other paste is `.original`.
  case paste(Clip.ID, as: PasteVariant = .original)
  case copy(Clip.ID)
  case tool(ShelfTool)
  /// The user picked a host action on a clip (S16): the helper sends
  /// `event.action` with the clip. The only way a clip reaches the host
  /// (DESIGN.md decision 5).
  case host(actionID: String, clipID: Clip.ID)
}

/// What the card area shows.
public enum ShelfDisplay: Sendable, Hashable {
  /// The first page has not arrived yet.
  case loading
  case cards
  /// No clips at all.
  case empty
  /// Clips exist, but none match the search text or chip.
  case noResults
  /// The source failed and there is nothing to show.
  case failed
}

/// One card in the row, with the title of the day section it starts.
public struct ShelfEntry: Sendable, Equatable, Identifiable {
  public let card: ShelfCard
  /// "Today", "Yesterday", ... on the first card of each day section.
  public let sectionTitle: String?
  public var id: Clip.ID { card.id }
}

/// The shelf: the one state the ToteUI shelf draws, and every decision it
/// needs (BUILD_PLAN S10). The view sends key presses, clicks, hovers and
/// chip taps here and draws what comes back.
@MainActor @Observable public final class ShelfModel {
  /// Cards per page. The row scrolls sideways, so a page is about 15
  /// screens of cards; more load as the end comes near.
  nonisolated public static let pageSize = 60
  /// Load the next page when a card this close to the end shows or is
  /// selected.
  nonisolated public static let loadMoreDistance = 10

  public private(set) var entries: [ShelfEntry] = []
  public private(set) var chips: [ShelfChip] = ShelfChip.row(categories: [])
  /// The user's categories, in shelf order (chip colours, card menus).
  public internal(set) var categories: [ClipCategory] = []
  public internal(set) var filter: ShelfFilter = .all
  /// The search box. Setting it searches again and selects the best match.
  public var searchText = "" {
    didSet { if searchText != oldValue { reload(keepSelection: false) } }
  }
  public internal(set) var selection: Clip.ID?
  public var focus: ShelfFocus = .cards
  /// Shelf (one row) or expanded (a grid). The expand button switches it;
  /// `NotchWindowController` makes the notch follow. Opening resets it.
  public private(set) var size: NotchSize = .shelf
  /// Columns of the expanded grid, as the view lays it out
  /// (`ShelfGridMetrics`). Up and Down in the grid move by this many.
  @ObservationIgnored public var gridColumns = 1
  public private(set) var hovered: Clip.ID?
  /// The card shown in the preview panel (S11 draws it).
  public private(set) var previewed: Clip.ID? {
    didSet { if previewed != oldValue { syncPreview() } }
  }
  /// The preview panel's state: the previewed card and its details (S11).
  public let preview: ShelfPreviewModel
  public var settings = ShelfSettings()
  /// The host's actions, in its order (S16). The cards offer the ones that
  /// fit their kind; the action with the quick note id also runs from the
  /// quick note button.
  public var hostActions: [ShelfHostAction] = []
  /// The host's look (S16, DESIGN.md decision 25).
  public var theme: HostTheme = .tote
  /// Pictures of files for the file cards and the preview (item R8). The
  /// window controller passes the views' own, so a delete can drop a
  /// clip's pictures from the cache the cards draw from. `nil`: file cards
  /// show the plain icon.
  @ObservationIgnored public var filePictures: FilePictures? {
    didSet { preview.filePictures = filePictures }
  }
  /// Trims the card pictures when the notch closes (R14b). The window
  /// controller passes the views' own. `nil`: pictures stay until the
  /// cache lets them go.
  @ObservationIgnored public var pictureMemory: ShelfPictureMemory?
  /// Background OCR waits while the notch is open (R14c rule A). `nil`:
  /// OCR is never held.
  @ObservationIgnored public var ocrHold: OCRHold?
  /// The one-time notice, while it shows (S16). The card area shows it
  /// instead of the cards.
  public var notice: ShelfNotice? { noticeHiddenThisOpen ? nil : pendingNotice }
  /// The notice until "Got it" (S16 review 1 ruling: only "Got it", or
  /// Enter, its key, marks it seen for good).
  private var pendingNotice: ShelfNotice?
  /// Another key hid the notice for this open only; the next open shows it
  /// again.
  private var noticeHiddenThisOpen = false
  /// The category editor (S12), when open. It takes the keyboard.
  public internal(set) var editor: CategoryEditor?
  /// The card menu, while it is open (item R4a, Tote's own menu). It
  /// takes the keyboard (`handleBeforeText`).
  public internal(set) var cardMenu: CardMenu?
  /// A chip's or the preview's menu, while it is open (item R4b). Never
  /// open together with `cardMenu`: opening one closes the other.
  public internal(set) var controlMenu: ControlMenu?
  /// The chip under the pointer, so a right click finds its category chip
  /// (as `hovered` for cards).
  public internal(set) var hoveredChip: ShelfChip?
  /// The button whose menu the current press closed (R4b review 1): the
  /// same press on that button then opens nothing, so a second press
  /// closes a pull-down menu. Cleared by the next press.
  @ObservationIgnored var menuClosedByPress: MenuButton?
  /// The clock of the menu's hover and hold delays. Tests set a manual one.
  @ObservationIgnored public var menuScheduler: any NotchScheduler = TaskNotchScheduler()
  @ObservationIgnored var menuTimer: (any NotchCancellable)?
  /// The hold timer of the press that opened the menu (item R7).
  @ObservationIgnored var menuPressTimer: (any NotchCancellable)?
  /// The "Deleted · Undo" bar (R6), while a delete can be undone.
  public internal(set) var undo: ShelfUndo?
  /// The message after a tool use (R10), until its time runs out.
  public internal(set) var toolMessage: ShelfToolMessage?
  @ObservationIgnored var toolMessageTimer: (any NotchCancellable)?
  /// A clip was deleted or put back in the store (R6): the helper sends
  /// the host the new clip count.
  @ObservationIgnored public var onHistoryChange: (@MainActor () -> Void)?
  /// Receives paste, copy, tool and host action requests.
  @ObservationIgnored public var onAction: (@MainActor (ShelfAction) -> Void)?

  public var cards: [ShelfCard] { entries.map(\.card) }

  public var display: ShelfDisplay {
    if !entries.isEmpty { return .cards }
    if failed { return .failed }
    if !loaded { return .loading }
    return searchText.isEmpty && filter == .all ? .empty : .noResults
  }

  /// No first page yet since `opened()`: shows `.loading`. Later loads keep
  /// the old cards on screen until the new ones arrive, so typing does not
  /// flash a spinner on every key.
  private var loaded = false
  private var failed = false
  var next: SearchCursor?
  private var query: SearchQuery?
  private var slots: [Clip.ID: QuickPasteSlot] = [:]
  /// What the loaded cards were built from, without text
  /// (`ShelfItem.keptOnShelf`): the card holds the only copy. Never build a
  /// card from these.
  var items: [ShelfItem] = []
  /// The last page load said no page comes after the loaded cards, so a
  /// refresh checks them down to the end of the history (R14d).
  @ObservationIgnored private var loadedToEnd = false
  /// Clips the shelf changed (a star, a pin, a category) that no refresh
  /// has read again yet (R14d). Kept until a refresh that read them shows,
  /// so a copy's refresh that replaces the star's refresh still reads the
  /// starred card.
  @ObservationIgnored private var changedIDs: Set<Clip.ID> = []
  /// Where each day section starts in `entries`, for the grid's arrows.
  @ObservationIgnored private var sectionStarts: [Int] = []

  @ObservationIgnored let source: any ShelfSource
  @ObservationIgnored private let now: @Sendable () -> Date
  @ObservationIgnored private let calendar: Calendar
  /// Bumped by every reload. A load that finishes after a newer one started
  /// is dropped, so a slow search for "in" never replaces the results of
  /// "invoice" that the user typed after it.
  @ObservationIgnored private var generation = 0
  @ObservationIgnored private var loadingMore = false
  @ObservationIgnored private var tasks: [Int: Task<Void, Never>] = [:]
  @ObservationIgnored private var nextTaskID = 0
  @ObservationIgnored private var noticeLedger: (any NoticeLedger)?
  /// The clip a drop just stored (R2b), selected once a load shows it.
  @ObservationIgnored private var pendingReveal: Clip.ID?
  /// Cards built since start, so tests can see what a reload costs.
  @ObservationIgnored private(set) var cardsBuilt = 0
  /// Deletes clips for the card menu and the delete keys (R6). `nil`:
  /// this shelf cannot delete (no Delete entry, the keys do nothing).
  @ObservationIgnored let deleter: (any ClipDeleteSource)?
  /// Runs the undo window's timer.
  @ObservationIgnored let scheduler: any NotchScheduler
  /// The delete the undo bar offers to undo.
  @ObservationIgnored var pendingDelete: PendingDelete?
  /// Clips deleted in this run and not put back. Loads leave them out, so
  /// a load that started before the store's delete finished does not show
  /// the card again. Ids are never reused (AUTOINCREMENT), so they stay.
  @ObservationIgnored var deletedIDs: Set<Clip.ID> = []

  /// `preview` reads the preview panel's details; without one, a source
  /// that is also a `ClipPreviewSource` (the store's) serves both. The
  /// same holds for `deleter` and `ClipDeleteSource`.
  public init(
    source: any ShelfSource, preview previewSource: (any ClipPreviewSource)? = nil,
    deleter: (any ClipDeleteSource)? = nil, scheduler: (any NotchScheduler)? = nil,
    now: @escaping @Sendable () -> Date = Date.init, calendar: Calendar = .current
  ) {
    self.source = source
    self.deleter = deleter ?? source as? any ClipDeleteSource
    self.scheduler = scheduler ?? TaskNotchScheduler()
    self.now = now
    self.calendar = calendar
    self.preview = ShelfPreviewModel(source: previewSource ?? source as? any ClipPreviewSource)
    preview.onCategoriesChanged = { [weak self] id in self?.refresh(changed: [id]) }
  }

  // MARK: - Opening and loading

  /// The shelf opened: a fresh start with the newest clip selected and the
  /// keyboard on the cards. The chip filter stays, the search text does not.
  public func opened() {
    pictureMemory?.notchOpened()
    ocrHold?.notchOpened()
    closeCardMenu()
    closeControlMenu()
    hoveredChip = nil
    pendingReveal = nil
    noticeHiddenThisOpen = false
    focus = .cards
    size = .shelf
    editor = nil
    hovered = nil
    previewed = nil
    loaded = false
    if searchText.isEmpty {
      reload(keepSelection: false)
    } else {
      searchText = ""
    }
  }

  /// The notch closed. Keeps only the first page, so the cards the user
  /// scrolled to do not stay in memory, and stops any load still running,
  /// which would put the dropped pages back. Without this, every later copy
  /// in any app reloaded and rebuilt all those cards on the main actor
  /// (audit finding 4: about 177 ms at 10,000 cards). The first page stays,
  /// so the next open shows cards at once while it loads again; `refresh()`
  /// keeps that page true to the store while closed.
  public func closed() {
    closeCardMenu()
    closeControlMenu()
    // A delete is final once the notch closes (R6): the bar is gone, so
    // nothing could undo it.
    finishUndo()
    generation += 1
    loadingMore = false
    next = nil
    if items.count > Self.pageSize {
      items.removeSubrange(Self.pageSize...)
      entries.removeSubrange(Self.pageSize...)
      loadedToEnd = false
      followEntries(keepSelection: true)
    }
    // R14c rule A: background OCR may read again.
    ocrHold?.notchClosed()
    // R14b: only the first cards' pictures stay while closed.
    pictureMemory?.notchClosed(
      firstCards: entries.prefix(ShelfPictureMemory.keptCards).map(\.card))
  }

  /// Loads again and keeps the selected card if it is still there. Call it
  /// when the history changes under the shelf (a new copy, a deletion).
  /// It still runs while closed, or a Clear history or sweep made then
  /// would show the deleted clips again on the next open (review round 1).
  ///
  /// R14d: it reads only the first page again. The cards the user scrolled
  /// to below it are checked by id (`ShelfSource.ids`) and keep their
  /// place and their built card; a clip that is gone leaves, a clip put
  /// back or never loaded in that range is read. Reloading every loaded
  /// card after each copy cost about 80 MB of peak memory at 10,000 cards
  /// (R14c).
  public func refresh() {
    refresh(changed: [])
  }

  /// `refresh()` after the shelf wrote to these clips (a star, a pin, a
  /// category): they are read again wherever they are, since a card below
  /// the first page is otherwise not read.
  func refresh(changed: Set<Clip.ID>) {
    changedIDs.formUnion(changed)
    reload(keepSelection: true)
  }

  /// A drop stored `id` (R2b, R2 decision 3): load again and show it first
  /// and selected. The chip filter and the search go back to all clips, or
  /// they could hide the new card. Newest is first, so the new card (or an
  /// equal older clip moved to the top) leads the row.
  public func reveal(_ id: Clip.ID) {
    pendingReveal = id
    focus = .cards
    filter = .all
    if searchText.isEmpty {
      reload(keepSelection: false)
    } else {
      // Its `didSet` loads again.
      searchText = ""
    }
  }

  /// Waits until every load and write started so far has finished.
  public func settle() async {
    repeat {
      while let task = tasks.values.first {
        await task.value
      }
      // A category change in the preview reloads the shelf, so wait again.
      await preview.settle()
    } while !tasks.isEmpty
  }

  private func reload(keepSelection: Bool) {
    generation += 1
    let generation = generation
    let query = filter.query(searchText: searchText)
    // A refresh keeps the pages the user scrolled to (and the selection
    // with them), but reads only the first page again (R14d): the cards
    // below it are checked by id, down to the last loaded card (or to the
    // end of the history, if the loads reached it).
    let checksTail = keepSelection && items.count > Self.pageSize
    let tailEnd = loadedToEnd ? nil : items.last.map { SearchCursor(after: $0.clip) }
    let changed = changedIDs
    self.query = query
    // The old cursor belongs to the old query. Until the new first page
    // sets its own, no page load may start, or it would page the new query
    // from the old position and skip every card in between.
    next = nil
    loadingMore = false
    run { [source] in
      do {
        async let newest = source.newest(limit: QuickPasteSlot.count)
        async let categories = source.categories()
        let page =
          if let query {
            try await source.page(query, limit: Self.pageSize, after: nil)
          } else {
            ShelfPage(items: [], next: nil)
          }
        var tail: Tail?
        if checksTail, let query, let first = page.next, generation == self.generation {
          tail = try await self.tail(of: query, after: first, through: tailEnd, changed: changed)
        }
        let (newestIDs, categoryList) = try await (newest, categories)
        guard generation == self.generation else { return }
        if case .category(let id) = self.filter, !categoryList.contains(where: { $0.id == id }) {
          // The category was deleted under the shelf.
          self.filter = .all
          self.setChips(ShelfChip.row(categories: categoryList))
          self.reload(keepSelection: keepSelection)
          return
        }
        self.setChips(ShelfChip.row(categories: categoryList))
        self.categories = categoryList.sorted { ($0.position, $0.id) < ($1.position, $1.id) }
        self.slots = QuickPasteSlot.slots(newestFirst: newestIDs)
        self.failed = false
        self.loaded = true
        self.changedIDs.subtract(changed)
        if let tail {
          self.show(
            page.items, then: tail.ids, reread: tail.reread, next: tail.next, keepSelection: true)
        } else {
          self.show(page.items, next: page.next, keepSelection: keepSelection)
        }
      } catch {
        guard generation == self.generation else { return }
        self.failed = true
        self.loaded = true
        self.show([], next: nil, keepSelection: false)
      }
    }
  }

  /// The cards below the first page, after a store change (R14d).
  private struct Tail {
    /// Every clip that matches, after the first page down to the loaded
    /// end, newest first.
    var ids: [Clip.ID]
    /// The clips among them read again: not loaded before, or changed by
    /// the shelf.
    var reread: [ShelfItem]
    /// Paging goes on from the old end.
    var next: SearchCursor?
  }

  /// The ids from just after the first page (`first`) down to the last
  /// loaded card (`end`; `nil`: the loads reached the end of the history),
  /// and the few clips among them the shelf must read. `nil` when the
  /// first page already reaches past the loaded cards, or when more clips
  /// than a page are new there (many copies at once): the shelf then
  /// starts again from the first page, as a new search does, rather than
  /// read them all.
  private func tail(
    of query: SearchQuery, after first: SearchCursor, through end: SearchCursor?,
    changed: Set<Clip.ID>
  ) async throws -> Tail? {
    if let end, (end.copiedAt, end.id) >= (first.copiedAt, first.id) { return nil }
    let ids = try await source.ids(query, after: first, through: end)
    let loaded = Set(items.map(\.clip.id))
    let unread = ids.filter {
      (!loaded.contains($0) || changed.contains($0)) && !deletedIDs.contains($0)
    }
    guard unread.count <= Self.pageSize else { return nil }
    let reread = unread.isEmpty ? [] : try await source.items(unread)
    return Tail(ids: ids, reread: reread, next: end)
  }

  private func loadMoreIfNear(_ id: Clip.ID) {
    guard let next, let query, !loadingMore,
      let index = entries.firstIndex(where: { $0.id == id }),
      index >= entries.count - Self.loadMoreDistance
    else { return }
    loadingMore = true
    let generation = generation
    run { [source] in
      let page = try? await source.page(query, limit: Self.pageSize, after: next)
      guard generation == self.generation else { return }
      self.loadingMore = false
      guard let page else { return }
      let known = Set(self.items.map(\.clip.id))
      let added = page.items.filter { !known.contains($0.clip.id) }
      self.append(added, next: page.next)
    }
  }

  /// Starts main-actor work and keeps it until it ends, for `settle()`.
  func run(_ work: @escaping @MainActor () async -> Void) {
    let id = nextTaskID
    nextTaskID += 1
    tasks[id] = Task { @MainActor in
      await work()
      self.tasks[id] = nil
    }
  }

  /// A refresh (`keepSelection`) reuses the card of every item that did not
  /// change: a copy made with the shelf open must not rebuild the thousands
  /// of cards the user scrolled to.
  ///
  /// `tail` (R14d): the ids of the cards below `items`, in order. A loaded
  /// card keeps its card (only its age, badge and categories follow,
  /// `ShelfCard.restamped`), a clip in `reread` gets its card from the new
  /// item, and an id that is neither (deleted while the ids were read) is
  /// left out. Kept items have no text, so none of these cards is built
  /// from them.
  func show(
    _ items: [ShelfItem], then tail: [Clip.ID] = [], reread: [ShelfItem] = [],
    next: SearchCursor?, keepSelection: Bool
  ) {
    var items = deletedIDs.isEmpty ? items : items.filter { !deletedIDs.contains($0.clip.id) }
    // Where each loaded clip is, not a copy of it: with 10,000 cards
    // loaded a dictionary of items and cards was about 5 MB more on every
    // refresh (R14d).
    let oldItems = self.items
    let oldEntries = self.entries
    var known: [Clip.ID: Int] = [:]
    if keepSelection {
      known.reserveCapacity(oldItems.count)
      for (index, item) in oldItems.enumerated() { known[item.clip.id] = index }
    }
    let categoryIDs = Set(categories.map(\.id))
    var kept: Set<Clip.ID> = []
    if !tail.isEmpty {
      let fresh = Dictionary(
        reread.map { ($0.clip.id, $0) }, uniquingKeysWith: { first, _ in first })
      var shown = Set(items.map(\.clip.id))
      for id in tail where !deletedIDs.contains(id) && shown.insert(id).inserted {
        if let item = fresh[id] {
          items.append(item)
        } else if let index = known[id] {
          var item = oldItems[index]
          item.categoryIDs.removeAll { !categoryIDs.contains($0) }
          items.append(item)
          kept.insert(id)
        }
      }
    }
    self.items = items.map(\.keptOnShelf)
    self.next = next
    loadedToEnd = next == nil
    var built = 0
    let entries = Self.entries(
      for: items, slots: slots, now: now(), calendar: calendar,
      reusing: { item, now, slot in
        let index = known[item.clip.id]
        if kept.contains(item.clip.id), let index {
          return oldEntries[index].card.restamped(
            copiedAt: item.clip.copiedAt, now: now, slot: slot, categories: categoryIDs)
        }
        guard let index, oldItems[index] == item.keptOnShelf,
          oldEntries[index].card.shortcut == slot?.label,
          oldEntries[index].card.age == RelativeTime.text(for: item.clip.copiedAt, now: now)
        else {
          built += 1
          return nil
        }
        return oldEntries[index].card
      })
    cardsBuilt += built
    self.entries = entries
    followEntries(keepSelection: keepSelection)
  }

  /// Adds a loaded page after the cards already shown, building only the
  /// new cards. Rebuilding every card made a page at card 9,900 cost
  /// 10,000 card builds on the main actor, and scrolling to the end of a
  /// 10,000-clip history took 15 s (S18 benchmark). The cards already
  /// shown keep what they were built with.
  private func append(_ added: [ShelfItem], next: SearchCursor?) {
    let added = deletedIDs.isEmpty ? added : added.filter { !deletedIDs.contains($0.clip.id) }
    let now = now()
    let lastDay = items.last.map {
      ShelfSectionDay(for: $0.clip.copiedAt, now: now, calendar: calendar)
    }
    items += added.map(\.keptOnShelf)
    self.next = next
    loadedToEnd = next == nil
    cardsBuilt += added.count
    entries += Self.entries(
      for: added, after: lastDay, slots: slots, now: now, calendar: calendar)
    followEntries(keepSelection: true)
  }

  /// Takes one card off the row (a delete, R6) and keeps every other card
  /// as it was built: the kept items have no text (R14b), so no card may be
  /// built from them again. Day headers are worked out again, so the card
  /// after a deleted first card of its day gets the header.
  func removeShown(_ id: Clip.ID) {
    let cards = Dictionary(
      entries.map { ($0.id, $0.card) }, uniquingKeysWith: { first, _ in first })
    items.removeAll { $0.clip.id == id }
    entries = Self.entries(
      for: items, slots: slots, now: now(), calendar: calendar,
      reusing: { item, _, _ in cards[item.clip.id] })
    followEntries(keepSelection: true)
  }

  /// The chips changed. A chip that is gone can no longer be under the
  /// pointer: its view may go without an exit, and a stale hover would let
  /// a right click off every card (in the search field) open that
  /// category's menu (R4b review 1, finding 2).
  private func setChips(_ chips: [ShelfChip]) {
    self.chips = chips
    if let hoveredChip, !chips.contains(hoveredChip) { self.hoveredChip = nil }
  }

  /// Selection, preview and hover after the cards changed.
  private func followEntries(keepSelection: Bool) {
    sectionStarts = ShelfGrid.sectionStarts(entries.map(\.sectionTitle))

    let ids = Set(entries.map(\.id))
    if let pendingReveal, ids.contains(pendingReveal) {
      selection = pendingReveal
      self.pendingReveal = nil
    } else if !(keepSelection && selection.map(ids.contains) == true) {
      selection = entries.first?.id
    }
    // An open preview follows the selection; with no cards left, it closes.
    if previewed != nil { previewed = selection }
    if let hovered, !ids.contains(hovered) { self.hovered = nil }
    if let cardMenu, !ids.contains(cardMenu.clipID) { closeCardMenu() }
    syncPreview()
  }

  /// Hands the previewed card (its newest version) and the categories to
  /// the preview panel.
  private func syncPreview() {
    let card = previewed.flatMap { id in entries.first { $0.id == id }?.card }
    preview.show(card, categories: categories)
    closeStaleControlMenu()
  }

  /// The cards of `items` in order, with a day header on the first card of
  /// each day. Plain and synchronous, so its cost can be measured alone.
  /// `after` is the day of the card before the first item, so a page that
  /// goes on with that day gets no second header. `reusing` returns a card
  /// already built for the item, or `nil` to build one.
  nonisolated static func entries(
    for items: [ShelfItem], after previousDay: ShelfSectionDay? = nil,
    slots: [Clip.ID: QuickPasteSlot], now: Date, calendar: Calendar,
    reusing: (ShelfItem, Date, QuickPasteSlot?) -> ShelfCard? = { _, _, _ in nil }
  ) -> [ShelfEntry] {
    var entries: [ShelfEntry] = []
    entries.reserveCapacity(items.count)
    var day = previousDay
    for item in items {
      let itemDay = ShelfSectionDay(for: item.clip.copiedAt, now: now, calendar: calendar)
      let slot = slots[item.clip.id]
      let card = reusing(item, now, slot) ?? ShelfCard(item, now: now, slot: slot)
      entries.append(ShelfEntry(card: card, sectionTitle: itemDay == day ? nil : itemDay.title))
      day = itemDay
    }
    return entries
  }

  // MARK: - Keyboard

  /// A key press in the open shelf. Returns `false` for keys the shelf does
  /// not use, so they go on to the text field or to macOS.
  @discardableResult
  public func handle(_ press: ShelfKeyPress) -> Bool {
    // The editor's text field has the keyboard; Esc goes to `escape()`.
    guard editor == nil else { return false }
    guard
      let command = ShelfKeyMap.command(
        for: press, focus: focus, size: size, searchIsEmpty: searchText.isEmpty,
        undoPending: undo != nil)
    else {
      return false
    }
    perform(command)
    return true
  }

  public func perform(_ command: ShelfCommand) {
    if notice != nil {
      // The cards are hidden behind the notice: a card command must not
      // act on a card the user cannot see. Enter is "Got it". Any other
      // card key only hides the notice until the next open; typing hides it
      // and goes on into the search field.
      switch command {
      case .activate:
        dismissNotice()
        return
      case .move, .togglePreview, .copy, .deleteSelected, .undoDelete:
        noticeHiddenThisOpen = true
        return
      case .focusSearch, .deleteBackwardInSearch:
        noticeHiddenThisOpen = true
      case .focusCards, .ignore:
        break
      }
    }
    switch command {
    case .move(let move):
      self.move(move)
    case .togglePreview:
      guard let selection else { return }
      previewed = previewed == nil ? selection : nil
    case .activate:
      guard let selection else { return }
      onAction?(settings.canPaste ? .paste(selection) : .copy(selection))
    case .copy:
      guard let selection else { return }
      onAction?(.copy(selection))
    case .focusSearch(let typing):
      focus = .search
      if let typing { searchText += typing }
    case .deleteBackwardInSearch:
      focus = .search
      if !searchText.isEmpty { searchText.removeLast() }
    case .focusCards:
      focus = .cards
    case .deleteSelected:
      guard let selection else { return }
      delete(selection)
    case .undoDelete:
      undoDelete()
    case .ignore:
      break
    }
  }

  private func move(_ move: ShelfMove) {
    guard !entries.isEmpty else { return }
    guard let current = selection.flatMap({ id in entries.firstIndex { $0.id == id } }) else {
      select(entries[0].id)
      return
    }
    let grid =
      size == .expanded
      ? ShelfGrid(
        sectionStarts: sectionStarts, count: entries.count, columns: gridColumns)
      // The shelf is one row: one section, as many columns as cards.
      : ShelfGrid(sectionStarts: [0], count: entries.count, columns: entries.count)
    guard let index = grid.index(moving: move, from: current) else {
      // Up from the top row of the grid.
      focus = .search
      return
    }
    select(entries[index].id)
  }

  private func select(_ id: Clip.ID) {
    selection = id
    if previewed != nil { previewed = id }
    loadMoreIfNear(id)
  }

  // MARK: - Pointer

  public func isSelected(_ id: Clip.ID) -> Bool { selection == id }

  /// The preview and favourite buttons show on the card under the pointer
  /// (DESIGN.md section 3).
  public func showsButtons(on id: Clip.ID) -> Bool { hovered == id }

  /// The three-dot button that opens the card's menu (item R3) shows on the
  /// card under the pointer and also on the selected card: else a user who
  /// only uses the keyboard never sees that a card has a menu, and the
  /// right click is the only way to put a clip in a category.
  ///
  /// They also stay while their own menu is open (R4b review 1), so the
  /// button that opened it stays lit when the pointer left the card for
  /// the menu.
  public func showsMoreButton(on id: Clip.ID) -> Bool {
    hovered == id || selection == id || openMenuButton == .moreButton(id)
  }

  public func click(_ id: Clip.ID) {
    select(id)
    let paste = settings.clickAction == .paste && settings.canPaste
    onAction?(paste ? .paste(id) : .copy(id))
  }

  /// A click on a card's tag label (item R13): the shelf filters to that
  /// tag exactly as typing its `@` filter does. The search box shows the
  /// filter, so the user sees why cards went away and can delete it. Never
  /// a paste or a copy: the label is not the card. Focus stays where it
  /// was, so Enter and the arrows go on working on the cards.
  public func filterByTag(_ tag: AutoTag) {
    guard let label = ShelfTagLabel(tag) else { return }
    searchText = label.searchText(adding: searchText)
  }

  /// The pointer entered (`inside`) or left a card. A late "left" for a card
  /// the pointer already left does not clear the card it is on now.
  public func hover(_ id: Clip.ID, inside: Bool) {
    if inside {
      hovered = id
    } else if hovered == id {
      hovered = nil
    }
  }

  /// The eye button.
  public func togglePreview(of id: Clip.ID) {
    if previewed == id {
      previewed = nil
    } else {
      selection = id
      previewed = id
    }
  }

  /// The star button. Writes to the store, then loads again.
  public func toggleFavourite(_ id: Clip.ID) {
    guard let card = entries.first(where: { $0.id == id })?.card else { return }
    run { [source] in
      try? await source.setFavourite(!card.isFavourite, clipID: id)
      self.refresh(changed: [id])
    }
  }

  /// The row of cards scrolled a card into view.
  public func cardAppeared(_ id: Clip.ID) {
    loadMoreIfNear(id)
  }

  // MARK: - Chips and tools

  public func tap(_ chip: ShelfChip) {
    if let filter = chip.filter(afterTapWhen: filter) {
      self.filter = filter
      reload(keepSelection: false)
    } else if chip == .newCategory {
      newCategory()
    }
  }

  /// A kind picked in the types chip's menu; `nil` is "All types". Picking
  /// the kind that is already on turns it off.
  public func pick(kind: ClipKind?) {
    let picked: ShelfFilter = kind.map { .kind($0) } ?? .all
    filter = picked == filter ? .all : picked
    reload(keepSelection: false)
  }

  public func use(_ tool: ShelfTool) {
    switch tool {
    case .expand:
      size = size == .shelf ? .expanded : .shelf
      return
    case .textCapture, .colorPicker:
      onAction?(.tool(tool))
      return
    case .quickNote:
      break
    }
    guard notice == nil, let selection, let quickNote = hostActions.quickNote else { return }
    pick(quickNote.id, on: selection)
  }

  // MARK: - Host actions (S16)

  /// The quick note button shows only when the host has something to call.
  public var showsQuickNote: Bool { hostActions.quickNote != nil }

  /// The host actions a card offers, for its menu (and S11's preview).
  public func actions(for id: Clip.ID) -> [ShelfHostAction] {
    guard let kind = entries.first(where: { $0.id == id })?.card.kind else { return [] }
    return hostActions.for(kind)
  }

  /// The host's buttons on a card (item R1), before its eye and star.
  public func cardButtons(for id: Clip.ID) -> [ShelfHostAction] {
    guard let kind = entries.first(where: { $0.id == id })?.card.kind else { return [] }
    return hostActions.cardButtons(for: kind)
  }

  /// A click on a host button on a card. The same as picking the action in
  /// the card's menu (user decision 3): the same guard, the same
  /// `event.action` with the clip, and the helper closes the notch.
  public func pressCardButton(_ actionID: ShelfHostAction.ID, on id: Clip.ID) {
    pick(actionID, on: id)
  }

  /// The user picked a host action on a card. Sends nothing for an action
  /// the card does not offer now: a menu drawn before the host changed its
  /// list must not send a clip the host did not ask for.
  public func pick(_ actionID: ShelfHostAction.ID, on id: Clip.ID) {
    // Behind the notice no card is shown, so nothing can be sent from one.
    guard notice == nil, actions(for: id).contains(where: { $0.id == actionID }) else { return }
    select(id)
    onAction?(.host(actionID: actionID, clipID: id))
  }

  /// An entry of a card's right-click menu (`ShelfCardMenu.items`). A host
  /// entry goes through `pick`, so its guard holds for menus too; the
  /// dividers and the Paste As and Categories submenus do nothing here.
  public func choose(_ item: ShelfCardMenu.Item, on id: Clip.ID) {
    switch item {
    case .host(let action): pick(action.id, on: id)
    case .pin: togglePin(id)
    case .favourite: toggleFavourite(id)
    case .delete: delete(id)
    case .divider, .pasteAs, .categories: break
    }
  }

  /// A pick in the card's "Paste As" submenu. Pastes nothing for a variant
  /// the card does not offer, or while the notice hides the cards: the same
  /// guard as a host action (`pick`).
  public func paste(_ id: Clip.ID, as variant: PasteVariant) {
    guard notice == nil, let card = entries.first(where: { $0.id == id })?.card,
      ShelfCardMenu.PasteOption.offered(for: card.kind).contains(where: { $0.variant == variant })
    else { return }
    select(id)
    onAction?(.paste(id, as: variant))
  }

  // MARK: - Notice (S16)

  /// Shows the one-time notice unless the ledger says the user has seen
  /// it. Call once at start; the notice then waits for the first open.
  public func offerFirstRunNotice(ledger: any NoticeLedger, hostName: String?) {
    guard !ledger.hasSeenFirstRunNotice() else { return }
    noticeLedger = ledger
    pendingNotice = .firstRun(hostName: hostName)
  }

  /// "Got it": hides the notice for good.
  public func dismissNotice() {
    guard pendingNotice != nil else { return }
    pendingNotice = nil
    noticeLedger?.markFirstRunNoticeSeen()
  }
}
