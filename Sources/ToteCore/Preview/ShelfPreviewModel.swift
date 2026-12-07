import Foundation
import Observation

/// The preview panel's state (BUILD_PLAN S11). `ShelfModel` tells it which
/// card is previewed; it loads that clip's details through a
/// `ClipPreviewSource`, off the main actor and only when the panel opens on
/// the clip, and the panel draws `state`.
@MainActor @Observable public final class ShelfPreviewModel {
  /// What the panel draws. `nil`: the panel is hidden.
  public private(set) var state: ShelfPreview?

  /// Called after the clip moved in or out of a category, so the shelf can
  /// load again (a shelf filtered by that category changes).
  @ObservationIgnored var onCategoriesChanged: (@MainActor () -> Void)?

  @ObservationIgnored private let source: (any ClipPreviewSource)?
  @ObservationIgnored private var card: ShelfCard?
  @ObservationIgnored private var detail: ClipPreviewDetail?
  @ObservationIgnored private var failed = false
  @ObservationIgnored private var categories: [ClipCategory] = []
  /// Bumped whenever the panel moves to another clip or closes. A load
  /// that answers after that is dropped, so arrowing quickly through cards
  /// never shows the details of a card already left.
  @ObservationIgnored private var generation = 0
  @ObservationIgnored private var tasks: [Int: Task<Void, Never>] = [:]
  @ObservationIgnored private var nextTaskID = 0

  init(source: (any ClipPreviewSource)?) {
    self.source = source
  }

  /// Shows `card` (or hides the panel for `nil`). The same clip again only
  /// takes the new card and category list: its details stay, so a shelf
  /// refresh does not read them again.
  func show(_ card: ShelfCard?, categories: [ClipCategory]) {
    self.categories = categories
    guard let card else {
      if self.card != nil { generation += 1 }
      self.card = nil
      detail = nil
      failed = false
      state = nil
      return
    }
    let isNewClip = self.card?.id != card.id
    self.card = card
    if isNewClip {
      generation += 1
      detail = nil
      failed = false
      load(card.id)
    }
    rebuild()
  }

  /// Puts the previewed clip in the category, or takes it out when it is
  /// already in it. Does nothing until the clip's categories are known.
  public func toggleCategory(_ categoryID: ClipCategory.ID) {
    guard let card, let detail, let source, state?.canMoveToCategory == true else { return }
    let member = !detail.categoryIDs.contains(categoryID)
    let generation = generation
    run {
      do {
        try await source.setCategory(categoryID, member: member, clipID: card.id)
      } catch {
        return
      }
      if generation == self.generation, var current = self.detail {
        if member {
          current.categoryIDs.insert(categoryID)
        } else {
          current.categoryIDs.remove(categoryID)
        }
        self.detail = current
        self.rebuild()
      }
      self.onCategoriesChanged?()
    }
  }

  /// Waits until every load and write started so far has finished.
  public func settle() async {
    while let task = tasks.values.first {
      await task.value
    }
  }

  var isSettled: Bool { tasks.isEmpty }

  private func load(_ id: Clip.ID) {
    guard let source else {
      failed = true
      return
    }
    let generation = generation
    run {
      let detail = try? await source.preview(of: id)
      guard generation == self.generation else { return }
      self.detail = detail
      self.failed = detail == nil
      self.rebuild()
    }
  }

  private func rebuild() {
    state = card.map {
      ShelfPreview(card: $0, detail: detail, failed: failed, categories: categories)
    }
  }

  private func run(_ work: @escaping @MainActor () async -> Void) {
    let id = nextTaskID
    nextTaskID += 1
    tasks[id] = Task { @MainActor in
      await work()
      self.tasks[id] = nil
    }
  }
}
