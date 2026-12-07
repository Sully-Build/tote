import Testing

@testable import ToteCore

/// A copy is a link only when its whole text is one URL. Near-misses that
/// must stay text are in the same table.
struct LinkDetectionTests {
  static let links: [String] = [
    "https://github.com/Sully-Build/tote",
    "  https://example.com/path?q=1&r=two#frag \n",
    "http://localhost:3000/api/v1",
    "https://例え.jp/パス",
    "ftp://files.example.org/pub/file.tar.gz",
    "mailto:hello@example.com",
    "file:///Users/me/Desktop/notes.txt",
    "vscode://file/Users/me/a.swift:12",
    "slack://channel?team=T1&id=C2",
    "www.apple.com",
    "www.apple.com/mac/",
  ]

  static let notLinks: [String] = [
    "https://",
    "https:///etc/passwd",
    "https:// example.com",
    "see https://example.com for more",
    "https://a.com\nhttps://b.com",
    "example.com",
    "hello@example.com",
    "localhost:3000",
    "C:\\Users\\me\\file.txt",
    "/usr/local/bin/node",
    "www.",
    "mailto:",
    "javascript:alert(1)",
    "1://x",
  ]

  @Test(arguments: links)
  func link(_ text: String) {
    let detection = ContentDetector.detect(
      DetectionInput(types: ["public.utf8-plain-text"], text: text))
    #expect(detection.kind == .link)
    #expect(detection.tags == [.url])
  }

  @Test(arguments: notLinks)
  func notALink(_ text: String) {
    let detection = ContentDetector.detect(
      DetectionInput(types: ["public.utf8-plain-text"], text: text))
    #expect(detection.kind != .link)
    #expect(!detection.tags.contains(.url))
  }

  /// Safari and Chrome put the URL type first when a link is copied.
  @Test func browserLinkCopy() {
    let detection = ContentDetector.detect(
      DetectionInput(
        types: ["public.url", "public.url-name", "public.utf8-plain-text"],
        text: "https://www.swift.org/documentation/"))
    #expect(detection == Detection(kind: .link, tags: [.url]))
  }

  /// Detection looks at only the start of a long copy, so a "URL" longer
  /// than that limit is text.
  @Test func urlLongerThanTheScanLimitIsText() {
    let text =
      "https://example.com/" + String(repeating: "a", count: ContentDetector.scanCharacterLimit)
    let detection = ContentDetector.detect(
      DetectionInput(types: ["public.utf8-plain-text"], text: text))
    #expect(detection.kind == .text)
  }
}
