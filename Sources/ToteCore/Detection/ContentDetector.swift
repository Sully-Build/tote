import Foundation

/// Picks the kind of a copy and its auto-tags (BUILD_PLAN S5). Pure: it reads
/// only its input, so it runs anywhere and every rule has a table test.
public enum ContentDetector {
  public static func detect(_ input: DetectionInput) -> Detection {
    if input.types.contains(where: fileTypes.contains) {
      return Detection(kind: .file)
    }
    let text = input.text.flatMap { $0.contains(where: { !$0.isWhitespace }) ? $0 : nil }
    if let firstImage = input.types.firstIndex(where: imageTypes.contains) {
      // An app lists its most faithful type first. A rich text copy that also
      // carries a picture of itself (Office, Pages) lists text first and must
      // stay text; a copied image that carries alt text lists the image first.
      let firstText = input.types.firstIndex(where: textTypes.contains)
      guard let text, let firstText, firstText < firstImage else {
        return Detection(kind: .image)
      }
      return detectText(text)
    }
    guard let text else { return Detection(kind: .text) }
    return detectText(text)
  }

  static func detectText(_ text: String) -> Detection {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    if isLink(trimmed) { return Detection(kind: .link, tags: [.url]) }
    if let color = parseColor(trimmed) { return Detection(kind: .color, tags: [.color], color: color) }
    return Detection(kind: .text)
  }

  /// Web schemes need a host right after `://`; other schemes (`file`, an
  /// app's own scheme) may start their path at once.
  static let webSchemes: Set<String> = ["http", "https", "ftp", "ftps", "ws", "wss"]

  /// The whole text is one URL: `scheme://…`, `mailto:…` or `www.…`. A URL
  /// inside a sentence, or a bare `example.com`, stays text, because names
  /// like `index.js` or `v1.2` would otherwise turn into links.
  static func isLink(_ text: String) -> Bool {
    guard !text.isEmpty, !text.contains(where: \.isWhitespace) else { return false }
    let lower = text.lowercased()
    if lower.hasPrefix("www.") {
      let rest = lower.dropFirst(4)
      return rest.contains(".") && rest.first != "." && rest.first != "/"
    }
    if lower.hasPrefix("mailto:") {
      return lower.dropFirst(7).contains("@")
    }
    guard let separator = lower.range(of: "://") else { return false }
    let scheme = lower[..<separator.lowerBound]
    guard scheme.count >= 2, let first = scheme.first, first.isASCII, first.isLetter,
      scheme.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "+.-".contains($0)) })
    else { return false }
    let rest = lower[separator.upperBound...]
    guard let restFirst = rest.first else { return false }
    return !webSchemes.contains(String(scheme)) || restFirst != "/"
  }

  static let fileTypes: Set<String> = ["public.file-url", "NSFilenamesPboardType"]

  static let imageTypes: Set<String> = [
    "public.png", "public.tiff", "public.jpeg", "public.heic", "public.heif",
    "com.compuserve.gif", "com.microsoft.bmp", "org.webmproject.webp", "public.svg-image",
    "Apple PNG pasteboard type", "NeXT TIFF v4.0 pasteboard type",
  ]

  static let textTypes: Set<String> = [
    "public.utf8-plain-text", "public.utf16-plain-text", "public.utf16-external-plain-text",
    "public.plain-text", "NSStringPboardType", "public.rtf", "public.rtfd", "com.apple.flat-rtfd",
    "NeXT Rich Text Format v1.0 pasteboard type", "public.html", "Apple HTML pasteboard type",
    "public.url",
  ]
}
