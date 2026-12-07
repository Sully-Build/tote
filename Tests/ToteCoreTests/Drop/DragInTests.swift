import CoreGraphics
import Testing

@testable import ToteCore

/// Item R2b: when a drag near the notch (or the pill) opens it as a drop
/// target. Pure decisions, no window, no real drag.
@MainActor @Suite struct DragInTests {
  nonisolated static let laptop = ScreenFixtures.macBookPro14
  nonisolated static let external = ScreenFixtures.external27

  // MARK: the zone

  struct ZoneCase: Sendable, CustomTestStringConvertible {
    var name: String
    var screen: ScreenInfo
    var point: CGPoint
    var near: Bool
    var testDescription: String { name }
  }

  /// Worked out by hand. Laptop notch closed body: x 664..848, y 950..982
  /// (184 x 32 at the top of a 1512 x 982 screen). External pill: centre x
  /// 1512 + 1280 = 2792, 160 x 20, top 1440 - 2 = 1438, so x 2712..2872,
  /// y 1418..1438. The zone adds 32 pt left, right and below; its top is
  /// the shape's top (inclusive, like `NotchGeometry.contains`).
  nonisolated static let zoneCases: [ZoneCase] = [
    ZoneCase(name: "notch centre", screen: laptop, point: CGPoint(x: 756, y: 970), near: true),
    ZoneCase(name: "notch top edge", screen: laptop, point: CGPoint(x: 756, y: 982), near: true),
    ZoneCase(name: "31 pt left", screen: laptop, point: CGPoint(x: 633, y: 970), near: true),
    ZoneCase(name: "33 pt left", screen: laptop, point: CGPoint(x: 631, y: 970), near: false),
    ZoneCase(name: "31 pt right", screen: laptop, point: CGPoint(x: 879, y: 970), near: true),
    ZoneCase(name: "32 pt right", screen: laptop, point: CGPoint(x: 880, y: 970), near: false),
    ZoneCase(name: "31 pt below", screen: laptop, point: CGPoint(x: 756, y: 919), near: true),
    ZoneCase(name: "33 pt below", screen: laptop, point: CGPoint(x: 756, y: 917), near: false),
    ZoneCase(
      name: "below-left corner", screen: laptop, point: CGPoint(x: 633, y: 919), near: true),
    ZoneCase(name: "far away", screen: laptop, point: CGPoint(x: 100, y: 500), near: false),
    ZoneCase(name: "pill centre", screen: external, point: CGPoint(x: 2792, y: 1428), near: true),
    ZoneCase(name: "pill top edge", screen: external, point: CGPoint(x: 2792, y: 1438), near: true),
    ZoneCase(
      name: "31 pt left of pill", screen: external, point: CGPoint(x: 2681, y: 1428), near: true),
    ZoneCase(
      name: "33 pt left of pill", screen: external, point: CGPoint(x: 2679, y: 1428), near: false),
    ZoneCase(
      name: "31 pt below pill", screen: external, point: CGPoint(x: 2792, y: 1387), near: true),
    ZoneCase(
      name: "33 pt below pill", screen: external, point: CGPoint(x: 2792, y: 1385), near: false),
    ZoneCase(
      name: "middle of the external screen", screen: external, point: CGPoint(x: 2792, y: 700),
      near: false),
  ]

  @Test(arguments: zoneCases)
  func theZoneIsTheClosedShapeGrownBy32Points(_ row: ZoneCase) {
    let style: NotchStyle = row.screen.notchSize == nil ? .pill : .notch
    let geometry = NotchGeometry.make(for: row.screen, style: style)
    #expect(DragIn.nearMargin == 32)
    #expect(DragIn.isNear(row.point, to: geometry) == row.near)
  }

  // MARK: what a drag carries

  struct TypesCase: Sendable, CustomTestStringConvertible {
    var name: String
    var types: [[PasteboardType]]
    var fromTote = false
    var opens: Bool
    var testDescription: String { name }
  }

  nonisolated static let typesCases: [TypesCase] = [
    TypesCase(name: "a Finder file", types: [[.fileURL, .plainText]], opens: true),
    TypesCase(name: "two Finder files", types: [[.fileURL], [.fileURL]], opens: true),
    TypesCase(name: "an image", types: [[.png]], opens: true),
    TypesCase(name: "a web image", types: [[.tiff, .url]], opens: true),
    TypesCase(name: "plain text", types: [[.plainText]], opens: true),
    TypesCase(name: "rich text only", types: [[.rtf]], opens: true),
    TypesCase(name: "a link only", types: [[.url]], opens: true),
    // R2 decision: refused at the drop, so the target must open to show it.
    TypesCase(
      name: "a file promise only (Photos)",
      types: [
        [.promisedFileURL, PasteboardType("com.apple.pasteboard.promised-file-content-type")]
      ],
      opens: true),
    TypesCase(
      name: "an old-style file promise only",
      types: [[PasteboardType("Apple files promise pasteboard type")]], opens: true),
    // Refused at the drop by rule 6; the target still opens and shows it.
    TypesCase(name: "concealed text", types: [[.concealed, .plainText]], opens: true),
    TypesCase(
      name: "an app's private type only", types: [[PasteboardType("com.example.private")]],
      opens: false),
    TypesCase(
      name: "a colour only", types: [[PasteboardType("com.apple.cocoa.pasteboard.color")]],
      opens: false),
    TypesCase(name: "no items", types: [], opens: false),
    TypesCase(name: "items with no types", types: [[], []], opens: false),
    TypesCase(name: "Tote's own card, a file", types: [[.fileURL]], fromTote: true, opens: false),
    TypesCase(name: "Tote's own card, text", types: [[.plainText]], fromTote: true, opens: false),
    TypesCase(
      name: "Tote's own card, an image with a promise", types: [[.png, .promisedFileURL]],
      fromTote: true, opens: false),
  ]

  @Test(arguments: typesCases)
  func onlyADragToteCanTakeOpensTheTarget(_ row: TypesCase) {
    let drag = DragSnapshot(itemTypes: row.types, fromTote: row.fromTote)
    #expect(DragIn.opensTarget(drag) == row.opens)
  }

  /// AppKit sends a drag to a view only when the view registered one of the
  /// drag's types, so every type that opens the target is registered.
  @Test func everyTypeThatOpensTheTargetIsRegistered() {
    let registered = Set(DragIn.registeredTypes)
    #expect(registered.count == DragIn.registeredTypes.count)
    for row in Self.typesCases where row.opens {
      #expect(
        row.types.joined().contains(where: registered.contains), "\(row.name)")
    }
    #expect(registered.contains(.fileURL))
    #expect(registered.contains(.promisedFileURL))
    #expect(!registered.contains(PasteboardType("com.example.private")))
  }

  // MARK: which screen

  struct TargetCase: Sendable, CustomTestStringConvertible {
    var name: String
    var openLaptopFirst = false
    var point: CGPoint
    /// 1 laptop, 2 external, nil none.
    var screen: UInt32?
    var testDescription: String { name }
  }

  nonisolated static let targetCases: [TargetCase] = [
    TargetCase(name: "near the laptop notch", point: CGPoint(x: 640, y: 960), screen: 1),
    TargetCase(name: "near the external pill", point: CGPoint(x: 2700, y: 1400), screen: 2),
    TargetCase(name: "middle of the laptop", point: CGPoint(x: 756, y: 500), screen: nil),
    TargetCase(name: "middle of the external", point: CGPoint(x: 2792, y: 700), screen: nil),
    // On the open shelf, far from the notch: the open shelf is the target.
    TargetCase(
      name: "on the laptop's open shelf", openLaptopFirst: true,
      point: CGPoint(x: 400, y: 700), screen: 1),
    TargetCase(
      name: "below the laptop's open shelf", openLaptopFirst: true,
      point: CGPoint(x: 400, y: 600), screen: nil),
  ]

  @Test(arguments: targetCases)
  func theTargetIsTheScreenWhoseNotchIsNear(_ row: TargetCase) {
    let model = NotchModel(scheduler: FakeScheduler())
    model.update(screens: [Self.laptop, Self.external], settings: NotchScreenSettings())
    if row.openLaptopFirst { model.pointerDown(at: CGPoint(x: 756, y: 970)) }
    #expect(model.dragTarget(at: row.point) == row.screen.map(ScreenID.init))
  }

  /// A screen set to off has no notch, so no drop target.
  @Test func aScreenSetToOffIsNeverATarget() {
    let model = NotchModel(scheduler: FakeScheduler())
    var settings = NotchScreenSettings()
    settings.modes[Self.external.key] = .off
    model.update(screens: [Self.laptop, Self.external], settings: settings)
    #expect(model.dragTarget(at: CGPoint(x: 2792, y: 1428)) == nil)
    #expect(model.dragTarget(at: CGPoint(x: 756, y: 970)) == ScreenID(1))
  }
}

/// The drop looks' words, pinned so a change is on purpose (the lead checks
/// them with the user).
@Suite struct NotchDropLookTextTests {
  @Test func theWordsAreShortAndPlain() {
    #expect(NotchDropLook.target.text == "Drop to save")
    #expect(NotchDropLook.target.detail == nil)
    #expect(NotchDropLook.refused.text == "Not saved")
    #expect(NotchDropLook.refused.detail == nil)
    for hint in DropRefusalHint.allCases {
      #expect(NotchDropLook.willRefuse(hint).text == "Not saved")
      #expect(NotchDropLook.willRefuse(hint).detail == hint.text)
    }
  }

  @Test(arguments: [
    (DropRefusalHint.paused, "Tote is paused"),
    (.ignoredApp, "Tote ignores this app"),
    (.privateContent, "The app marked this private"),
    (.skippedType, "Tote skips this type"),
    (.unsupported, "Tote can't save this kind yet"),
    (.tooLarge, "Too large to save"),
    (.notReady, "Tote is still starting"),
    (.fromTote, "This came from Tote"),
  ])
  func eachReasonHasOneShortLine(_ hint: DropRefusalHint, _ text: String) {
    #expect(hint.text == text)
  }
}

/// Round 1 fix 1: R2a's refusals that need no content, as the reason the
/// early look shows.
@Suite struct DropRefusalHintTests {
  @Test(arguments: [
    (DropOutcome.notReady, DropRefusalHint?.some(.notReady)),
    (.skipped(.rule(.paused)), .paused),
    (.skipped(.rule(.ignoredApp("com.apple.finder"))), .ignoredApp),
    (.skipped(.rule(.sensitiveType("org.nspasteboard.ConcealedType"))), .privateContent),
    (.skipped(.rule(.sensitiveType("com.agilebits.onepassword"))), .privateContent),
    (.skipped(.rule(.skippedType("public.rtf"))), .skippedType),
    (.skipped(.rule(.sensitiveContent(.cardNumber))), .privateContent),
    (.skipped(.rule(.tooLarge(byteCount: 2, limit: 1))), .tooLarge),
    (.skipped(.nothingToStore), .unsupported),
    (.skipped(.unreadable), .unsupported),
    (.skipped(.ownWrite), .fromTote),
    (.stored(1), nil),
    (.failed, nil),
  ])
  func eachRefusalHasAReason(_ outcome: DropOutcome, _ hint: DropRefusalHint?) {
    #expect(DropRefusalHint(outcome) == hint)
  }
}
