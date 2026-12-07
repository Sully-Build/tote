import Testing

@testable import ToteCore

/// The four colour rows of the preview panel (BUILD_PLAN S11: HEX, RGB,
/// CMYK, HSL). Expected values are worked by hand from the formulas in CSS
/// Color 4 (HSL) and the usual naive CMYK, not by calling the code.
@Suite struct ColorFormatsTests {
  static func color(_ red: Int, _ green: Int, _ blue: Int, alpha: Double = 1) -> ShelfColor {
    ShelfColor(
      red: Double(red) / 255, green: Double(green) / 255, blue: Double(blue) / 255, alpha: alpha)
  }

  static let cases: [(ShelfColor, hex: String, rgb: String, cmyk: String, hsl: String)] = [
    // r 224, g 122, b 95. max .878, min .373: l .626, d .506, s .675,
    // h 60 * (27 / 129) = 12.6. k = 1 - .878 = 12%, m = .4 / .878 = 46%,
    // y = .506 / .878 = 58%.
    (
      color(224, 122, 95), "#E07A5F", "rgb(224, 122, 95)", "cmyk(0%, 46%, 58%, 12%)",
      "hsl(13, 68%, 63%)"
    ),
    (color(0, 0, 0), "#000000", "rgb(0, 0, 0)", "cmyk(0%, 0%, 0%, 100%)", "hsl(0, 0%, 0%)"),
    (
      color(255, 255, 255), "#FFFFFF", "rgb(255, 255, 255)", "cmyk(0%, 0%, 0%, 0%)",
      "hsl(0, 0%, 100%)"
    ),
    (
      color(255, 0, 0), "#FF0000", "rgb(255, 0, 0)", "cmyk(0%, 100%, 100%, 0%)", "hsl(0, 100%, 50%)"
    ),
    (
      color(0, 0, 255), "#0000FF", "rgb(0, 0, 255)", "cmyk(100%, 100%, 0%, 0%)",
      "hsl(240, 100%, 50%)"
    ),
    // r 61, g 64, b 91: max = b. h = 60 * ((61 - 64) / 30 + 4) = 234. l = 152 / 510
    // = .298, s = 30 / 152 = .197. k = 1 - 91 / 255 = 64%, c = 30 / 91 = 33%,
    // m = 27 / 91 = 30%.
    (
      color(61, 64, 91), "#3D405B", "rgb(61, 64, 91)", "cmyk(33%, 30%, 0%, 64%)",
      "hsl(234, 20%, 30%)"
    ),
    // Magenta-ish red: max = r, g < b gives a negative sector, so the hue
    // wraps to 360 - 60 * (64 / 255 / 1) = 345.
    (
      color(255, 0, 64), "#FF0040", "rgb(255, 0, 64)", "cmyk(0%, 100%, 75%, 0%)",
      "hsl(345, 100%, 50%)"
    ),
    // Half transparent: alpha shows in every format that has one.
    (
      color(255, 0, 0, alpha: 0.5), "#FF000080", "rgba(255, 0, 0, 0.5)", "cmyk(0%, 100%, 100%, 0%)",
      "hsla(0, 100%, 50%, 0.5)"
    ),
    (
      color(129, 178, 154, alpha: 128.0 / 255), "#81B29A80", "rgba(129, 178, 154, 0.5)",
      "cmyk(28%, 0%, 13%, 30%)", "hsla(151, 24%, 60%, 0.5)"
    ),
  ]

  @Test(arguments: cases)
  func everyFormat(_ value: (ShelfColor, String, String, String, String)) {
    let formats = ColorFormats(value.0)
    #expect(formats.hex == value.1)
    #expect(formats.rgb == value.2)
    #expect(formats.cmyk == value.3)
    #expect(formats.hsl == value.4)
  }

  @Test func alphaKeepsTwoDecimalsWithoutTrailingZeros() {
    #expect(ColorFormats(Self.color(0, 0, 0, alpha: 0.25)).rgb == "rgba(0, 0, 0, 0.25)")
    #expect(ColorFormats(Self.color(0, 0, 0, alpha: 0.333)).rgb == "rgba(0, 0, 0, 0.33)")
    #expect(ColorFormats(Self.color(0, 0, 0, alpha: 0)).rgb == "rgba(0, 0, 0, 0)")
  }

  /// The preview reads a colour clip with S5's parser, so `rgb()` and
  /// `hsl()` text gets its rows too, not only hex.
  @Test func previewColorReadsEveryCSSFormTheDetectorKnows() {
    #expect(ShelfColor(previewText: " #e07a5f ") == Self.color(224, 122, 95))
    #expect(ShelfColor(previewText: "rgb(61, 64, 91)") == Self.color(61, 64, 91))
    #expect(ShelfColor(previewText: "hsl(0, 100%, 50%)") == Self.color(255, 0, 0))
    #expect(ShelfColor(previewText: "teal-ish") == nil)
    #expect(ShelfColor(previewText: "") == nil)
  }
}
