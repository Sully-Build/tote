import Foundation
import Testing

@testable import ToteCore

/// The three-dot "more" button on a card (item R3, user decision 1): it
/// shows on the card under the pointer and on the selected card, so a user
/// who only uses the keyboard sees it too. The other buttons (host buttons,
/// eye, star) stay hover only. The same rule holds in the shelf and in the
/// expanded view.
@MainActor @Suite struct MoreButtonTests {
  enum State: String, Sendable { case hovered, selected, both, neither }

  struct Row: Sendable, CustomTestStringConvertible {
    let size: NotchSize
    let state: State
    let showsMore: Bool
    let showsButtons: Bool
    var testDescription: String { "\(size), \(state.rawValue)" }
  }

  nonisolated static let rows: [Row] = [NotchSize.shelf, .expanded].flatMap { size in
    [
      Row(size: size, state: .hovered, showsMore: true, showsButtons: true),
      Row(size: size, state: .selected, showsMore: true, showsButtons: false),
      Row(size: size, state: .both, showsMore: true, showsButtons: true),
      Row(size: size, state: .neither, showsMore: false, showsButtons: false),
    ]
  }

  let model = ShelfModel(
    source: FakeShelfSource(ShelfModelTests.clips(5)), now: { ShelfModelTests.now },
    calendar: ShelfModelTests.calendar)

  @Test(arguments: rows)
  func theMoreButtonShowsOnTheHoveredAndTheSelectedCard(row: Row) async throws {
    model.opened()
    await model.settle()
    if row.size == .expanded { model.use(.expand) }
    #expect(model.size == row.size)
    let selected = try #require(model.selection)
    let other = try #require(model.entries.map(\.id).first { $0 != selected })
    let card: Clip.ID
    switch row.state {
    case .hovered:
      card = other
      model.hover(other, inside: true)
    case .selected:
      card = selected
      // The pointer is on another card: only the selection counts here.
      model.hover(other, inside: true)
    case .both:
      card = selected
      model.hover(selected, inside: true)
    case .neither:
      card = other
    }
    #expect(model.showsMoreButton(on: card) == row.showsMore)
    #expect(model.showsButtons(on: card) == row.showsButtons)
  }

  /// The selection moves with the keyboard, and the button moves with it.
  @Test func theButtonFollowsTheSelection() async throws {
    model.opened()
    await model.settle()
    let first = try #require(model.selection)
    #expect(model.handle(ShelfKeyPress(.right)))
    let second = try #require(model.selection)
    #expect(second != first)
    #expect(model.showsMoreButton(on: second))
    #expect(!model.showsMoreButton(on: first))
  }

  // MARK: the menu it opens

  /// R3 removed S16's hover "send" menu: the card menu (from the three dots
  /// and from a right click) is now the only list of every host action on
  /// a card. Every action the card's kind takes is in it, also the ones the
  /// card shows as buttons (R1) and the ones past the 2-button limit.
  @Test(arguments: [Clip.ID(1), 2, 3, 4])
  func theCardMenuListsEveryHostActionTheCardTakes(clip: Clip.ID) async throws {
    let clips = [
      ShelfModelTests.clip(1, "a note"), ShelfModelTests.clip(2, kind: .image),
      ShelfModelTests.clip(3, kind: .file), ShelfModelTests.clip(4, kind: .link),
    ]
    let model = ShelfModel(
      source: FakeShelfSource(clips), now: { ShelfModelTests.now },
      calendar: ShelfModelTests.calendar)
    let all = [
      ShelfHostAction(
        id: "chat", label: "Chat", kinds: nil, symbol: "bubble.left", isCardButton: true),
      ShelfHostAction(
        id: "attach", label: "Attach", kinds: [.image, .file], symbol: "paperclip",
        isCardButton: true),
      ShelfHostAction(
        id: "third", label: "Third", kinds: nil, symbol: "star.circle", isCardButton: true),
      ShelfHostAction(id: "note", label: "Note", kinds: [.text, .image]),
      ShelfHostAction(id: "files", label: "Files", kinds: [.file]),
    ]
    model.hostActions = all
    model.opened()
    await model.settle()
    let kind = try #require(clips.first { $0.id == clip }?.kind)
    let expected = all.filter { $0.kinds?.contains(kind) ?? true }.map(\.id)
    let menu = try #require(model.menu(for: clip))
    let listed = menu.items.compactMap { item -> ShelfHostAction.ID? in
      if case .host(let action) = item { action.id } else { nil }
    }
    #expect(listed == expected)
    #expect(!expected.isEmpty)
  }
}
