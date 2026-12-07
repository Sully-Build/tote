import AppKit
import SnapshotTesting
import SwiftUI
import Testing

@testable import ToteCore
@testable import ToteUI

/// The three-dot "more" button (item R3): last in the row on a hovered
/// text and image card, alone on the selected card without hover, and the
/// full row of 5 on the narrowest expanded-view card. Each card is a real
/// `ShelfCardCell`, so its buttons come from the model as in the app.
/// References live in `__Snapshots__/MoreButtonSnapshotTests/`. Record on
/// purpose only.
@MainActor @Suite struct MoreButtonSnapshotTests {
  private func loaded(_ actions: [ShelfHostAction]) async -> ShelfModel {
    let model = ShelfModel(
      source: StaticShelfSource(ShelfFixtures.items, categories: ShelfViewSnapshotTests.categories),
      now: { ShelfFixtures.now }, calendar: ShelfFixtures.calendar)
    model.hostActions = actions
    model.opened()
    await model.settle()
    return model
  }

  private func image(
    of id: Clip.ID, in model: ShelfModel, cardSize: CGSize? = nil
  ) throws -> NSImage {
    var resources = ShelfFixtures.resources
    if let cardSize { resources.theme.cardSize = cardSize }
    let card = try #require(model.entries.first { $0.id == id }?.card)
    let size = CGSize(
      width: resources.theme.cardSize.width + 16, height: resources.theme.cardSize.height + 16)
    let view = ShelfCardCell(model: model, card: card, resources: resources)
      .padding(8)
      .background(Color.black)
    return SnapshotRenderer.image(of: view, size: size)
  }

  private func assert(_ image: NSImage, named name: String) {
    assertSnapshot(
      of: image, as: .image(precision: 1, perceptualPrecision: 0.98), named: name,
      testName: "more")
  }

  /// Hover on a text card: eye, star, then the three dots. Its host action
  /// is menu only, so no host button.
  @Test func aHoveredTextCard() async throws {
    let model = await loaded([HostButtonSnapshotTests.quickNote])
    model.hover(2, inside: true)
    #expect(model.selection != 2)
    assert(try image(of: 2, in: model), named: "text-hover")
  }

  /// Hover on an image card: a host button, eye, star, three dots.
  @Test func aHoveredImageCard() async throws {
    let model = await loaded([HostButtonSnapshotTests.chat, HostButtonSnapshotTests.quickNote])
    model.hover(4, inside: true)
    #expect(model.selection != 4)
    assert(try image(of: 4, in: model), named: "image-hover")
  }

  /// The selected card with the pointer elsewhere: only the three dots,
  /// so a keyboard user sees the menu is there; eye and star stay hover
  /// only, and the resting markers stay in the footer.
  @Test func theSelectedCardWithoutHover() async throws {
    let model = await loaded([HostButtonSnapshotTests.chat])
    // The text card, chosen with the keyboard; the pointer is on the link.
    model.handle(ShelfKeyPress(.right))
    #expect(model.selection == 2)
    model.hover(3, inside: true)
    assert(try image(of: 2, in: model), named: "selected")
  }

  /// The longest row (2 host buttons, eye, star, three dots: 180 pt) on
  /// the narrowest expanded-view card (200 pt): nothing clips. A text card
  /// (with the row's backing and fade) and an image card.
  @Test(arguments: [(Clip.ID(2), "expanded-narrowest-text"), (4, "expanded-narrowest-image")])
  func theFullRowOnTheNarrowestExpandedCard(id: Clip.ID, name: String) async throws {
    let model = await loaded([
      HostButtonSnapshotTests.chat, HostButtonSnapshotTests.note, HostButtonSnapshotTests.quickNote,
    ])
    model.use(.expand)
    model.hover(id, inside: true)
    #expect(model.cardButtons(for: id).count == 2)
    let narrowest = ShelfGridMetrics(
      width: ShelfGridMetrics.minimumCardWidth, cardShape: ShelfFixtures.resources.theme.cardSize
    ).cardSize
    #expect(narrowest.width == ShelfGridMetrics.minimumCardWidth)
    assert(try image(of: id, in: model, cardSize: narrowest), named: name)
  }

  /// S16 saw a SwiftUI `Menu` draw its label faded in this panel. The
  /// three dots must draw exactly like a plain button face.
  @Test func theThreeDotsDrawLikeTheOtherButtons() throws {
    let size = CGSize(width: 44, height: 44)
    let model = ShelfModel(source: StaticShelfSource([]))
    let menu = MoreButton(menu: CardMenuOpener(model: model, id: 1))
      .padding(8).background(Color.black)
    let face = CardButtonFace(symbol: MoreButton.symbol, isVertical: true)
      .padding(8).background(Color.black)
    let menuPixels = try #require(Self.pixels(SnapshotRenderer.image(of: menu, size: size)))
    let facePixels = try #require(Self.pixels(SnapshotRenderer.image(of: face, size: size)))
    #expect(menuPixels == facePixels)
  }

  private static func pixels(_ image: NSImage) -> Data? {
    guard let rep = image.representations.first as? NSBitmapImageRep, let data = rep.bitmapData
    else { return nil }
    return Data(bytes: data, count: rep.bytesPerRow * rep.pixelsHigh)
  }
}
