import AppKit
import SnapshotTesting
import SwiftUI
import Testing

@testable import ToteCore
@testable import ToteUI

/// The host's buttons on a hovered card (item R1): one button, two (a third
/// marked action does not show), the expanded view, and a long label that
/// changes nothing (icon only). References live in
/// `__Snapshots__/HostButtonSnapshotTests/`. Record on purpose only.
@MainActor @Suite struct HostButtonSnapshotTests {
  static let chat = ShelfHostAction(
    id: "send-to-chat", label: "Send to chat", kinds: nil, symbol: "bubble.left",
    isCardButton: true)
  static let attach = ShelfHostAction(
    id: "attach", label: "Attach", kinds: [.image], symbol: "paperclip", isCardButton: true)
  static let note = ShelfHostAction(
    id: "note", label: "Note", kinds: nil, symbol: "note.text", isCardButton: true)
  /// Marked, but a card shows at most 2 buttons.
  static let third = ShelfHostAction(
    id: "third", label: "Third", kinds: nil, symbol: "star.circle", isCardButton: true)
  /// Menu only (S16's look).
  static let quickNote = ShelfHostAction(
    id: "quick-note", label: "Quick note", kinds: [.text, .image])

  private func loaded(_ actions: [ShelfHostAction]) async -> ShelfModel {
    let model = ShelfModel(
      source: StaticShelfSource(ShelfFixtures.items, categories: ShelfViewSnapshotTests.categories),
      now: { ShelfFixtures.now }, calendar: ShelfFixtures.calendar)
    model.hostActions = actions
    model.opened()
    await model.settle()
    return model
  }

  private func assertShelf(_ model: ShelfModel, named name: String) {
    let screen = NotchViewSnapshotTests.notchScreen
    let geometry = NotchGeometry.make(for: screen, style: .notch)
    let view = NotchView(geometry: geometry, phase: .open, size: model.size) {
      ShelfView(
        model: model, cameraWidth: geometry.outline(for: .closed).body.width,
        resources: ShelfFixtures.resources)
    }
    .background(Color(white: 0.82))
    assertSnapshot(
      of: SnapshotRenderer.image(of: view, size: geometry.canvas(for: model.size).size),
      as: .image(precision: 1, perceptualPrecision: 0.98), named: name, testName: "buttons")
  }

  // MARK: in the shelf

  /// A text card: the send menu, one host button, eye, star.
  @Test func aHoveredCardWithOneHostButton() async {
    let model = await loaded([Self.chat, Self.quickNote])
    model.hover(2, inside: true)
    #expect(model.cardButtons(for: 2).map(\.id) == ["send-to-chat"])
    assertShelf(model, named: "shelf-one-button")
  }

  /// A text card: two host buttons. The image-only action is skipped, and
  /// the third marked action is in the menu only.
  @Test func aHoveredCardWithTwoHostButtons() async {
    let model = await loaded([Self.chat, Self.attach, Self.note, Self.third, Self.quickNote])
    model.hover(2, inside: true)
    #expect(model.cardButtons(for: 2).map(\.id) == ["send-to-chat", "note"])
    assertShelf(model, named: "shelf-two-buttons")
  }

  // MARK: in the expanded view

  @Test func aHoveredCardInTheExpandedViewWithHostButtons() async {
    let model = await loaded([Self.chat, Self.attach, Self.quickNote])
    model.use(.expand)
    model.hover(4, inside: true)
    #expect(model.size == .expanded)
    assertShelf(model, named: "expanded-two-buttons")
  }

  // MARK: a long label

  /// The label is only the tooltip and the spoken name: a card with the
  /// longest label (40 characters) draws exactly like one with a short
  /// label.
  @Test func aLongLabelDoesNotChangeTheCard() throws {
    let long = ShelfHostAction(
      id: "send-to-chat", label: String(repeating: "W", count: HostActionCheck.maxLabelLength),
      kinds: nil, symbol: "bubble.left", isCardButton: true)
    let longImage = card(buttons: [long, Self.attach])
    let shortImage = card(buttons: [Self.chat, Self.attach])
    assertSnapshot(
      of: longImage, as: .image(precision: 1, perceptualPrecision: 0.98),
      named: "card-long-label", testName: "buttons")
    let longPixels = try #require(Self.pixels(longImage))
    let shortPixels = try #require(Self.pixels(shortImage))
    #expect(longPixels == shortPixels)
  }

  private func card(buttons: [ShelfHostAction]) -> NSImage {
    let resources = ShelfFixtures.resources
    let size = CGSize(
      width: resources.theme.cardSize.width + 16, height: resources.theme.cardSize.height + 16)
    let card = ShelfCard(
      ShelfFixtures.items[3], now: ShelfFixtures.now, slot: QuickPasteSlot(digit: 4))
    let view = ShelfCardView(
      card: card, isSelected: false, showsButtons: true, resources: resources,
      actions: buttons + [Self.quickNote], hostButtons: buttons
    )
    .padding(8)
    .background(Color.black)
    return SnapshotRenderer.image(of: view, size: size)
  }

  private static func pixels(_ image: NSImage) -> Data? {
    guard let rep = image.representations.first as? NSBitmapImageRep, let data = rep.bitmapData
    else { return nil }
    return Data(bytes: data, count: rep.bytesPerRow * rep.pixelsHigh)
  }
}
