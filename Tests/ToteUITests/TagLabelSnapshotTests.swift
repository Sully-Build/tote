import AppKit
import SnapshotTesting
import SwiftUI
import Testing

@testable import ToteCore
@testable import ToteUI

/// Tag labels next to the age (item R13): one and two labels on a shelf
/// card, two labels under the hover row, and the narrowest expanded-view
/// card, where the labels give way before the app icon, the age, the pin
/// and star and the `^⌘N` badge. Each card is a real `ShelfCardCell`, so
/// its labels come from the store's tags through the model as in the app.
/// Image and file cards never carry content tags (detection tags text
/// only), so they have no case here. References live in
/// `__Snapshots__/TagLabelSnapshotTests/`. Record on purpose only.
@MainActor @Suite struct TagLabelSnapshotTests {
  static func item(
    _ id: Clip.ID, _ text: String, tags: Set<AutoTag>, age: TimeInterval,
    pinned: Bool = false, favourite: Bool = false
  ) -> ShelfItem {
    var clip = ShelfFixtures.clip(id, .text, text, age: age, favourite: favourite)
    clip.isPinned = pinned
    return ShelfItem(clip: clip, tags: tags)
  }

  static let items: [ShelfItem] = [
    item(1, "Error: connect ECONNREFUSED 127.0.0.1:5432", tags: [.error], age: 60),
    item(
      2,
      """
      TypeError: Cannot read properties of undefined (reading 'id')
          at renderCard (/app/src/shelf.js:42:17)
          at Array.map (<anonymous>)
          at render (/app/src/shelf.js:12:9)
      """, tags: [.error, .stackTrace], age: 240),
    // The widest footer: a long age, pin, star, badge and three tags.
    item(
      3,
      """
      $ npm test
      npm ERR! Test failed.  See above for more details.
          at Object.<anonymous> (/app/test/run.js:3:11)
          at Module._compile (node:internal/modules/cjs/loader:1256:14)
      """, tags: [.error, .stackTrace, .terminalOutput], age: 29 * 86_400, pinned: true,
      favourite: true),
  ]

  private func loaded(_ actions: [ShelfHostAction] = []) async -> ShelfModel {
    let model = ShelfModel(
      source: StaticShelfSource(Self.items), now: { ShelfFixtures.now },
      calendar: ShelfFixtures.calendar)
    model.hostActions = actions
    model.opened()
    await model.settle()
    return model
  }

  private static var narrowest: CGSize {
    ShelfGridMetrics(
      width: ShelfGridMetrics.minimumCardWidth, cardShape: ShelfFixtures.resources.theme.cardSize
    ).cardSize
  }

  private func assertCard(
    _ id: Clip.ID, in model: ShelfModel, cardSize: CGSize? = nil,
    hoveredLabel: AutoTag? = nil, named name: String
  ) throws {
    var resources = ShelfFixtures.resources
    if let cardSize { resources.theme.cardSize = cardSize }
    let card = try #require(model.entries.first { $0.id == id }?.card)
    let size = CGSize(
      width: resources.theme.cardSize.width + 16, height: resources.theme.cardSize.height + 16)
    var cell = ShelfCardCell(model: model, card: card, resources: resources)
    cell.hoveredLabel = hoveredLabel
    let view =
      cell
      .padding(8)
      .background(Color.black)
    assertSnapshot(
      of: SnapshotRenderer.image(of: view, size: size),
      as: .image(precision: 1, perceptualPrecision: 0.98), named: name, testName: "tags")
  }

  /// "error" alone, after "1 min ago". The newest card starts selected, so
  /// the selection moves on to keep the outline off this one.
  @Test func oneLabel() async throws {
    let model = await loaded()
    model.handle(ShelfKeyPress(.right))
    #expect(model.cards.first { $0.id == 1 }?.tagLabels.map(\.text) == ["error"])
    try assertCard(1, in: model, named: "text-one-label")
  }

  /// A Node error with its trace: "error" and "stack trace".
  @Test func twoLabels() async throws {
    let model = await loaded()
    #expect(model.cards.first { $0.id == 2 }?.tagLabels.map(\.text) == ["error", "stack trace"])
    try assertCard(2, in: model, named: "text-two-labels")
  }

  /// The longest age in the first hour, "59 min ago": both labels still
  /// fit on a shelf card.
  @Test func twoLabelsAfterTheLongestMinuteAge() async throws {
    var items = Self.items
    items[1].clip.copiedAt = ShelfFixtures.now.addingTimeInterval(-59 * 60)
    let model = ShelfModel(
      source: StaticShelfSource(items), now: { ShelfFixtures.now },
      calendar: ShelfFixtures.calendar)
    model.opened()
    await model.settle()
    try assertCard(2, in: model, named: "text-two-labels-59-min")
  }

  /// Hover: the button row at the top and the labels at the bottom do not
  /// meet.
  @Test func twoLabelsUnderTheHoverRow() async throws {
    let model = await loaded([HostButtonSnapshotTests.chat, HostButtonSnapshotTests.quickNote])
    model.hover(2, inside: true)
    try assertCard(2, in: model, named: "text-two-labels-hover")
  }

  /// UI review round 1: the pointer on the "error" label (the card is
  /// hovered too): brighter words and fill, so the label reads as
  /// something to click. "stack trace" keeps its resting look.
  @Test func aHoveredLabel() async throws {
    let model = await loaded([HostButtonSnapshotTests.chat, HostButtonSnapshotTests.quickNote])
    model.hover(2, inside: true)
    try assertCard(2, in: model, hoveredLabel: .error, named: "text-label-hover")
  }

  /// The narrowest expanded-view card (200 pt): the labels take what the
  /// footer has left. Here the second label goes; the age and badge stay.
  @Test func twoLabelsOnTheNarrowestExpandedCard() async throws {
    let model = await loaded()
    model.use(.expand)
    #expect(Self.narrowest.width == ShelfGridMetrics.minimumCardWidth)
    try assertCard(2, in: model, cardSize: Self.narrowest, named: "expanded-narrowest-two-labels")
  }

  /// The widest footer on the narrowest card: "29 days ago", pin, star and
  /// badge. The labels give way, never the age, icon, markers or badge.
  @Test func theWidestFooterOnTheNarrowestExpandedCard() async throws {
    let model = await loaded()
    model.use(.expand)
    try assertCard(3, in: model, cardSize: Self.narrowest, named: "expanded-narrowest-crowded")
  }

  /// The same widest footer on a shelf card (240 pt).
  @Test func theWidestFooterOnAShelfCard() async throws {
    let model = await loaded()
    try assertCard(3, in: model, named: "text-crowded")
  }

  /// The hover look per background (UI review round 1): resting text 60 %
  /// and fill 9 %; hovered 90 % and 18 %. On a picture or colour: text
  /// 80 % on a 35 % black fill; hovered 100 % on 55 %.
  @Test(arguments: [
    (false, false, 0.6, 0.09), (true, false, 0.9, 0.18),
    (false, true, 0.8, 0.35), (true, true, 1.0, 0.55),
  ])
  func theLabelLook(hovered: Bool, fullBleed: Bool, text: Double, fill: Double) {
    let look = TagLabelLook(hovered: hovered, onFullBleed: fullBleed)
    #expect(look.textOpacity == text)
    #expect(look.fillOpacity == fill)
    #expect(look.fillIsBlack == fullBleed)
    #expect(TagLabelLook.pressedOpacity == 0.7)
  }
}
