import Foundation

extension ContentDetector {
  /// Reads a CSS colour that is the whole text: `#rgb`, `#rgba`, `#rrggbb`,
  /// `#rrggbbaa`, `rgb()`/`rgba()` and `hsl()`/`hsla()` in the comma or the
  /// space syntax. Returns `nil` for anything else, including values out of
  /// range, so a sentence that only mentions a colour stays text.
  public static func parseColor(_ text: String) -> DetectedColor? {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard trimmed.count <= 64 else { return nil }
    let lower = trimmed.lowercased()
    if lower.hasPrefix("#") { return parseHex(lower.dropFirst()) }
    for name in ["rgba", "rgb", "hsla", "hsl"] {
      guard lower.hasPrefix(name + "("), lower.hasSuffix(")") else { continue }
      let body = lower.dropFirst(name.count + 1).dropLast()
      guard let parts = functionArguments(body) else { return nil }
      return name.hasPrefix("rgb") ? rgb(parts) : hsl(parts)
    }
    return nil
  }

  /// Three or four digit hex made only of decimal digits, such as `#123`, is
  /// far more often an issue or PR number than a colour. It counts as a
  /// colour only when every digit is the same (`#000`, `#333`, `#9999`).
  private static func parseHex(_ digits: Substring) -> DetectedColor? {
    guard [3, 4, 6, 8].contains(digits.count), digits.allSatisfy(\.isHexDigit) else {
      return nil
    }
    if digits.count <= 4, digits.allSatisfy(\.isNumber), Set(digits).count > 1 {
      return nil
    }
    let full = digits.count <= 4 ? String(digits.flatMap { [$0, $0] }) : String(digits)
    var values: [Double] = []
    var index = full.startIndex
    while index < full.endIndex {
      let next = full.index(index, offsetBy: 2)
      values.append(Double(Int(full[index..<next], radix: 16)!) / 255)
      index = next
    }
    return DetectedColor(
      red: values[0], green: values[1], blue: values[2], alpha: values.count == 4 ? values[3] : 1)
  }

  /// Splits `a, b, c[, d]` or `a b c[ / d]` into three channels and an
  /// optional alpha. Mixed syntax (`255 0 0, 0.5`) is refused.
  private static func functionArguments(_ body: Substring) -> (
    channels: [Substring], alpha: Substring?
  )? {
    let parts: [Substring]
    var alpha: Substring?
    if body.contains(",") {
      guard !body.contains("/") else { return nil }
      parts = body.split(separator: ",", omittingEmptySubsequences: false).map(trim)
      guard parts.count == 3 || parts.count == 4 else { return nil }
      alpha = parts.count == 4 ? parts[3] : nil
      return (Array(parts.prefix(3)), alpha)
    }
    let halves = body.split(separator: "/", omittingEmptySubsequences: false)
    guard halves.count <= 2 else { return nil }
    if halves.count == 2 {
      alpha = trim(halves[1])
      guard let value = alpha, !value.isEmpty, !value.contains(where: \.isWhitespace) else {
        return nil
      }
    }
    parts = halves[0].split(whereSeparator: \.isWhitespace)
    guard parts.count == 3 else { return nil }
    return (parts, alpha)
  }

  private static func rgb(_ parts: (channels: [Substring], alpha: Substring?)) -> DetectedColor? {
    let percent = parts.channels.map { $0.hasSuffix("%") }
    // CSS does not allow numbers and percentages mixed across channels.
    guard Set(percent).count == 1 else { return nil }
    var channels: [Double] = []
    for part in parts.channels {
      if part.hasSuffix("%") {
        guard let value = number(part.dropLast()), (0...100).contains(value) else { return nil }
        channels.append(value / 100)
      } else {
        guard let value = number(part), (0...255).contains(value) else { return nil }
        channels.append(value / 255)
      }
    }
    guard let alpha = alphaValue(parts.alpha) else { return nil }
    return DetectedColor(red: channels[0], green: channels[1], blue: channels[2], alpha: alpha)
  }

  private static func hsl(_ parts: (channels: [Substring], alpha: Substring?)) -> DetectedColor? {
    var hueText = parts.channels[0]
    if hueText.hasSuffix("deg") { hueText = hueText.dropLast(3) }
    guard let hue = number(hueText),
      parts.channels[1].hasSuffix("%"), parts.channels[2].hasSuffix("%"),
      let saturation = number(parts.channels[1].dropLast()), (0...100).contains(saturation),
      let lightness = number(parts.channels[2].dropLast()), (0...100).contains(lightness),
      let alpha = alphaValue(parts.alpha)
    else { return nil }
    let (red, green, blue) = hslToRGB(
      hue: hue.truncatingRemainder(dividingBy: 360), saturation: saturation / 100,
      lightness: lightness / 100)
    return DetectedColor(red: red, green: green, blue: blue, alpha: alpha)
  }

  /// The standard HSL to RGB formula (CSS Color 4, section 7.1).
  private static func hslToRGB(hue: Double, saturation: Double, lightness: Double) -> (
    Double, Double, Double
  ) {
    let hue = hue < 0 ? hue + 360 : hue
    let chroma = (1 - abs(2 * lightness - 1)) * saturation
    let sector = hue / 60
    let second = chroma * (1 - abs(sector.truncatingRemainder(dividingBy: 2) - 1))
    let match = lightness - chroma / 2
    let (red, green, blue): (Double, Double, Double)
    switch sector {
    case ..<1: (red, green, blue) = (chroma, second, 0)
    case ..<2: (red, green, blue) = (second, chroma, 0)
    case ..<3: (red, green, blue) = (0, chroma, second)
    case ..<4: (red, green, blue) = (0, second, chroma)
    case ..<5: (red, green, blue) = (second, 0, chroma)
    default: (red, green, blue) = (chroma, 0, second)
    }
    return (red + match, green + match, blue + match)
  }

  /// Alpha is a number from 0 to 1 or a percentage; absent means opaque.
  private static func alphaValue(_ text: Substring?) -> Double? {
    guard let text else { return 1 }
    if text.hasSuffix("%") {
      guard let value = number(text.dropLast()), (0...100).contains(value) else { return nil }
      return value / 100
    }
    guard let value = number(text), (0...1).contains(value) else { return nil }
    return value
  }

  /// A plain decimal such as `12`, `-120` or `0.5`. `Double("nan")` and
  /// `Double("1e3")` are refused: they are not CSS colour numbers.
  private static func number(_ text: Substring) -> Double? {
    guard !text.isEmpty,
      text.allSatisfy({ $0.isASCII && ($0.isNumber || $0 == "." || $0 == "-" || $0 == "+") })
    else { return nil }
    return Double(text)
  }

  private static func trim(_ text: Substring) -> Substring {
    Substring(text.trimmingCharacters(in: .whitespaces))
  }
}
