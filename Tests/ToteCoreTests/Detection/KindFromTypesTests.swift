import Testing

@testable import ToteCore

/// Which kind a copy is when its pasteboard types decide it (files and
/// images), before any text is looked at. Type lists are what the apps
/// named in each row put on the pasteboard, in their declared order.
struct KindFromTypesTests {
  struct Row: CustomTestStringConvertible, Sendable {
    let label: String
    let types: [String]
    let text: String?
    let kind: DetectedKind
    var testDescription: String { label }
  }

  static let rows: [Row] = [
    Row(
      label: "Finder file: file URL, name as text, icon as TIFF",
      types: ["public.file-url", "public.utf8-plain-text", "com.apple.icns", "public.tiff"],
      text: "report.pdf", kind: .file),
    Row(
      label: "Finder, three files (one file URL per item)",
      types: ["public.file-url", "public.utf8-plain-text", "public.file-url", "public.file-url"],
      text: "a.png", kind: .file),
    Row(
      label: "old-style file list type",
      types: ["NSFilenamesPboardType"], text: nil, kind: .file),
    Row(
      label: "screenshot to clipboard (PNG only)",
      types: ["public.png"], text: nil, kind: .image),
    Row(
      label: "Preview: TIFF and PDF",
      types: ["public.tiff", "com.adobe.pdf"], text: nil, kind: .image),
    Row(
      label: "browser Copy Image: TIFF first, then HTML with alt text",
      types: ["public.tiff", "public.html", "public.utf8-plain-text"],
      text: "A cat", kind: .image),
    Row(
      label: "JPEG, HEIC, GIF and WebP are images",
      types: ["public.jpeg", "public.heic", "com.compuserve.gif", "org.webmproject.webp"],
      text: nil, kind: .image),
    Row(
      label: "legacy PNG and TIFF names",
      types: ["Apple PNG pasteboard type", "NeXT TIFF v4.0 pasteboard type"],
      text: nil, kind: .image),
    Row(
      label: "rich text that also carries a picture of itself (text first)",
      types: ["public.rtf", "public.html", "public.utf8-plain-text", "public.png"],
      text: "Quarterly numbers", kind: .text),
    Row(
      label: "image type first but no readable text",
      types: ["public.html", "public.tiff"], text: nil, kind: .image),
    Row(
      label: "image first, text blank",
      types: ["public.utf8-plain-text", "public.png"], text: "   \n", kind: .image),
    Row(
      label: "plain text only",
      types: ["public.utf8-plain-text"], text: "hello there", kind: .text),
    Row(
      label: "unknown private types, no text",
      types: ["com.example.private"], text: nil, kind: .text),
    Row(
      label: "no types at all",
      types: [], text: nil, kind: .text),
  ]

  @Test(arguments: rows)
  func kind(_ row: Row) {
    let detection = ContentDetector.detect(DetectionInput(types: row.types, text: row.text))
    #expect(detection.kind == row.kind)
  }

  @Test(arguments: rows.filter({ $0.kind == .file || $0.kind == .image }))
  func filesAndImagesGetNoTags(_ row: Row) {
    let detection = ContentDetector.detect(DetectionInput(types: row.types, text: row.text))
    #expect(detection.tags.isEmpty)
  }

  /// The store (S2) and the wire (S1) use the same seven kinds by raw value,
  /// so the adapter can map one to the other without a table.
  @Test func kindsMatchTheProtocolKinds() {
    #expect(
      DetectedKind.allCases.map(\.rawValue)
        == ["text", "link", "image", "file", "color", "code", "json"])
    for kind in DetectedKind.allCases {
      #expect(ToteProtocol.ClipKind(rawValue: kind.rawValue) != nil)
    }
  }
}
