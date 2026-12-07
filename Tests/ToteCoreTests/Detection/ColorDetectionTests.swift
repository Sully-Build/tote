import Testing

@testable import ToteCore

/// Colour formats from DESIGN.md: hex, rgb, hsl. Expected values are worked
/// by hand (for example hsl(210, 50%, 40%) is #336699).
struct ColorDetectionTests {
  struct Row: CustomTestStringConvertible, Sendable {
    let text: String
    let color: DetectedColor
    var testDescription: String { text }
  }

  static let colors: [Row] = [
    Row(text: "#ff0000", color: DetectedColor(red: 1, green: 0, blue: 0)),
    Row(text: "#F00", color: DetectedColor(red: 1, green: 0, blue: 0)),
    Row(text: "#336699", color: DetectedColor(red: 0.2, green: 0.4, blue: 0.6)),
    Row(
      text: "  #ABCDEF\n", color: DetectedColor(red: 171 / 255, green: 205 / 255, blue: 239 / 255)),
    Row(
      text: "#33669980", color: DetectedColor(red: 0.2, green: 0.4, blue: 0.6, alpha: 128 / 255)),
    Row(text: "#0f08", color: DetectedColor(red: 0, green: 1, blue: 0, alpha: 136 / 255)),
    Row(text: "#000", color: DetectedColor(red: 0, green: 0, blue: 0)),
    Row(text: "#999999", color: DetectedColor(red: 0.6, green: 0.6, blue: 0.6)),
    Row(text: "#123456", color: DetectedColor(red: 18 / 255, green: 52 / 255, blue: 86 / 255)),
    Row(text: "rgb(255, 0, 0)", color: DetectedColor(red: 1, green: 0, blue: 0)),
    Row(text: "RGB(255,128,0)", color: DetectedColor(red: 1, green: 128 / 255, blue: 0)),
    Row(text: "rgba(0, 0, 255, 0.5)", color: DetectedColor(red: 0, green: 0, blue: 1, alpha: 0.5)),
    Row(
      text: "rgb(51 102 153 / 50%)",
      color: DetectedColor(red: 0.2, green: 0.4, blue: 0.6, alpha: 0.5)),
    Row(text: "rgb(100%, 50%, 0%)", color: DetectedColor(red: 1, green: 0.5, blue: 0)),
    Row(text: "hsl(120, 100%, 50%)", color: DetectedColor(red: 0, green: 1, blue: 0)),
    Row(text: "hsl(0 100% 50%)", color: DetectedColor(red: 1, green: 0, blue: 0)),
    Row(
      text: "hsla(210, 50%, 40%, 0.25)",
      color: DetectedColor(red: 0.2, green: 0.4, blue: 0.6, alpha: 0.25)),
    Row(text: "hsl(240deg 100% 25% / 1)", color: DetectedColor(red: 0, green: 0, blue: 0.5)),
    Row(text: "hsl(-120, 100%, 50%)", color: DetectedColor(red: 0, green: 0, blue: 1)),
    Row(text: "hsl(480, 100%, 50%)", color: DetectedColor(red: 0, green: 1, blue: 0)),
  ]

  static let notColors: [String] = [
    "#12345",
    "#ggg",
    "#ff00000",
    "#",
    "ff0000",
    "#123",
    "#1234",
    "rgb(256, 0, 0)",
    "rgb(255, 0)",
    "rgb(255, 0, 0, 0, 0)",
    "rgba(0, 0, 0, 1.5)",
    "rgb(10%, 0, 0)",
    "rgb(255 0 0, 0.5)",
    "rgb(-1, 0, 0)",
    "rgb(a, b, c)",
    "hsl(120, 101%, 50%)",
    "hsl(120, 100, 50)",
    "#ff0000 is red",
    "rgb(255, 0, 0) and blue",
    "rgb 255 0 0",
  ]

  @Test(arguments: colors)
  func color(_ row: Row) throws {
    let detection = ContentDetector.detect(
      DetectionInput(types: ["public.utf8-plain-text"], text: row.text))
    #expect(detection.kind == .color)
    #expect(detection.tags == [.color])
    let color = try #require(detection.color)
    #expect(abs(color.red - row.color.red) < 1e-9)
    #expect(abs(color.green - row.color.green) < 1e-9)
    #expect(abs(color.blue - row.color.blue) < 1e-9)
    #expect(abs(color.alpha - row.color.alpha) < 1e-9)
  }

  @Test(arguments: notColors)
  func notAColor(_ text: String) {
    let detection = ContentDetector.detect(
      DetectionInput(types: ["public.utf8-plain-text"], text: text))
    #expect(detection.kind != .color)
    #expect(detection.color == nil)
    #expect(!detection.tags.contains(.color))
  }
}
