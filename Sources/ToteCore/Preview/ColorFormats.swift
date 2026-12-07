import Foundation

extension ShelfColor {
  /// The colour of a colour clip, for the preview panel. Uses S5's parser,
  /// the same one that made the clip a colour, so every colour the detector
  /// accepts (`#hex`, `rgb()`, `hsl()`) gets its rows, not only hex.
  public init?(previewText text: String) {
    guard let color = ContentDetector.parseColor(text) else { return nil }
    self.init(red: color.red, green: color.green, blue: color.blue, alpha: color.alpha)
  }
}

/// A colour written four ways for the preview panel (BUILD_PLAN S11: HEX,
/// RGB, CMYK, HSL), in CSS notation so each row can be pasted into code as
/// it is. Alpha shows only when the colour is not opaque.
public struct ColorFormats: Sendable, Equatable {
  public let hex: String
  public let rgb: String
  /// Naive device-free CMYK (no colour profile). Good enough to read off a
  /// value; print work needs a profile, which is out of scope.
  public let cmyk: String
  public let hsl: String

  public init(_ color: ShelfColor) {
    let red = Self.clamped(color.red)
    let green = Self.clamped(color.green)
    let blue = Self.clamped(color.blue)
    let alpha = Self.clamped(color.alpha)
    let bytes = [red, green, blue].map { Int(($0 * 255).rounded()) }
    let opaque = Int((alpha * 255).rounded()) == 255
    let alphaText = Self.decimal(alpha)

    hex =
      "#"
      + (bytes + (opaque ? [] : [Int((alpha * 255).rounded())]))
      .map { String(format: "%02X", $0) }.joined()
    let channels = bytes.map(String.init).joined(separator: ", ")
    rgb = opaque ? "rgb(\(channels))" : "rgba(\(channels), \(alphaText))"

    let key = 1 - max(red, green, blue)
    let ink: [Double] =
      key >= 1 ? [0, 0, 0] : [red, green, blue].map { (1 - $0 - key) / (1 - key) }
    cmyk = "cmyk(" + (ink + [key]).map { "\(Self.percent($0))%" }.joined(separator: ", ") + ")"

    let high = max(red, green, blue)
    let low = min(red, green, blue)
    let delta = high - low
    let lightness = (high + low) / 2
    let saturation = delta == 0 ? 0 : delta / (1 - abs(2 * lightness - 1))
    var hue: Double
    if delta == 0 {
      hue = 0
    } else if high == red {
      hue = 60 * ((green - blue) / delta).truncatingRemainder(dividingBy: 6)
    } else if high == green {
      hue = 60 * ((blue - red) / delta + 2)
    } else {
      hue = 60 * ((red - green) / delta + 4)
    }
    if hue < 0 { hue += 360 }
    // 359.6 rounds to 360, which is 0 on the colour wheel.
    let degrees = Int(hue.rounded()) % 360
    let hslBody = "\(degrees), \(Self.percent(saturation))%, \(Self.percent(lightness))%"
    hsl = opaque ? "hsl(\(hslBody))" : "hsla(\(hslBody), \(alphaText))"
  }

  private static func clamped(_ value: Double) -> Double {
    value.isFinite ? min(max(value, 0), 1) : 0
  }

  private static func percent(_ value: Double) -> Int {
    Int((value * 100).rounded())
  }

  /// `0.5`, `0.33`, `0`: two decimals at most, no trailing zeros, always a
  /// dot (not the Mac's decimal comma), since CSS needs a dot.
  private static func decimal(_ value: Double) -> String {
    var text = String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), value)
    while text.contains("."), text.hasSuffix("0") { text.removeLast() }
    if text.hasSuffix(".") { text.removeLast() }
    return text
  }
}
