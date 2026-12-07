import AppKit
import Foundation
import Testing

@testable import ToteCore

/// The copy each shelf tool hands to the capture pipeline (S15). The
/// pipeline then runs the same rules, detection and store as for a real copy.
@Suite struct ToolClipTests {
  static let app = SourceApp(bundleID: "com.example.Sketchpad", name: "Sketchpad")
  static let at = Date(timeIntervalSince1970: 1_800_000_000)

  // MARK: colour picker

  static let colors: [(PickedColor, String)] = [
    (PickedColor(red: 224 / 255, green: 122 / 255, blue: 95 / 255), "#E07A5F"),
    (PickedColor(red: 0, green: 0, blue: 0), "#000000"),
    (PickedColor(red: 1, green: 1, blue: 1), "#FFFFFF"),
    // Rounded to the nearest byte, not cut.
    (PickedColor(red: 0.5, green: 0.25, blue: 0.75), "#8040BF"),
    // Wide-gamut leftovers outside 0...1 are clamped, not wrapped.
    (PickedColor(red: 1.2, green: -0.1, blue: 0.5), "#FF0080"),
    // A sampled screen pixel is opaque; any alpha is dropped, so the clip is
    // the colour the user saw.
    (PickedColor(red: 0, green: 0, blue: 1, alpha: 0.5), "#0000FF"),
    (PickedColor(red: .nan, green: 0, blue: 0), "#000000"),
  ]

  @Test(arguments: colors)
  func aPickedColourIsOnePlainTextItemInHex(_ color: PickedColor, _ hex: String) throws {
    let copy = ToolClip.color(color, sourceApp: Self.app, at: Self.at)

    #expect(copy.items.count == 1)
    let item = try #require(copy.items.first)
    #expect(item.representations.map(\.type) == [ToolClip.textType])
    #expect(item.data(for: ToolClip.textType) == Data(hex.utf8))
    #expect(copy.sourceApp == Self.app)
    #expect(copy.capturedAt == Self.at)
  }

  @Test func theHexIsAColourToTypeDetection() {
    let copy = ToolClip.color(
      PickedColor(red: 17 / 255, green: 34 / 255, blue: 51 / 255), sourceApp: nil, at: Self.at)
    let text = String(decoding: copy.items[0].representations[0].data, as: UTF8.self)

    #expect(text == "#112233")
    #expect(
      ContentDetector.detect(DetectionInput(types: [ToolClip.textType.rawValue], text: text)).kind
        == .color)
  }

  // MARK: text capture

  static let texts: [(String, String?)] = [
    ("Invoice number 48213\nShipped to Lisbon", "Invoice number 48213\nShipped to Lisbon"),
    ("  \n Tote release plan \n\n", "Tote release plan"),
    ("line one\n\n  indented line two", "line one\n\n  indented line two"),
    ("", nil),
    (" \n\t\n ", nil),
  ]

  @Test(arguments: texts)
  func recognisedTextIsTrimmedAndBlankTextMakesNoClip(_ text: String, _ stored: String?) {
    let copy = ToolClip.text(text, sourceApp: Self.app, at: Self.at)

    #expect(
      copy.map { String(decoding: $0.items[0].representations[0].data, as: UTF8.self) } == stored)
    #expect(copy?.items.count ?? 1 == 1)
    #expect(
      copy?.items.first?.representations.map(\.type) ?? [ToolClip.textType] == [ToolClip.textType])
    #expect(copy?.sourceApp ?? Self.app == Self.app)
  }

  /// AGENTS.md worst case: OCR text has no size limit of its own, so trimming
  /// must stay linear in one long line and in a sea of blank space.
  @Test func trimmingHugeRecognisedTextStaysFast() {
    let line = String(repeating: "x", count: 8 << 20)
    let blank = String(repeating: " \n", count: 4 << 20)
    let wrapped = blank + "word" + blank

    let copies = expectWithinBudget(.seconds(4)) {
      [line, blank, wrapped].map { ToolClip.text($0, sourceApp: nil, at: Self.at) }
    }

    #expect(copies[0]?.items[0].representations[0].data.count == 8 << 20)
    #expect(copies[1] == nil)
    #expect(copies[2]?.items[0].representations[0].data == Data("word".utf8))
  }

  // MARK: NSColorSampler's colour to sRGB

  @Test func anSRGBColourKeepsItsParts() throws {
    let color = try #require(
      PickedColor(nsColor: NSColor(srgbRed: 0.2, green: 0.4, blue: 0.6, alpha: 1)))
    #expect(abs(color.red - 0.2) < 0.0001)
    #expect(abs(color.green - 0.4) < 0.0001)
    #expect(abs(color.blue - 0.6) < 0.0001)
  }

  /// The sampler gives the colour in the screen's space (Display P3 on most
  /// Macs). Hex on the web means sRGB, so it is converted, not copied.
  @Test func aDisplayP3ColourIsConvertedToSRGB() throws {
    let color = try #require(
      PickedColor(nsColor: NSColor(displayP3Red: 1, green: 0, blue: 0, alpha: 1)))
    // P3 red is outside sRGB: red above 1 or green/blue below 0 after the
    // conversion, so the hex clamps it to pure red.
    #expect(color.red > 0.99)
    #expect(
      ToolClip.color(color, sourceApp: nil, at: Self.at).items[0].representations[0].data
        == Data("#FF0000".utf8))
  }

  @Test func aGreyColourBecomesThreeEqualParts() throws {
    let color = try #require(PickedColor(nsColor: NSColor(white: 0.5, alpha: 1)))
    #expect(abs(color.red - color.green) < 0.0001)
    #expect(abs(color.green - color.blue) < 0.0001)
  }

  @Test func aPatternColourHasNoSRGBPartsAndPicksNothing() {
    let image = NSImage(size: NSSize(width: 2, height: 2))
    #expect(PickedColor(nsColor: NSColor(patternImage: image)) == nil)
  }
}
