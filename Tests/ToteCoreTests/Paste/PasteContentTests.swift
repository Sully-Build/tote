import Foundation
import Testing

@testable import ToteCore

/// What Tote puts on the pasteboard for a clip and a paste variant
/// (BUILD_PLAN S8: "write the clip with all its types"; plain text,
/// uppercase, lowercase, capitalised).
@Suite struct PasteContentTests {
  static let plain = PasteboardType("public.utf8-plain-text")
  static let rtf = PasteboardType("public.rtf")
  static let html = PasteboardType("public.html")
  static let fileURL = PasteboardType("public.file-url")

  static func rep(_ type: PasteboardType, _ text: String) -> PasteboardRepresentation {
    PasteboardRepresentation(type: type, data: Data(text.utf8))
  }

  static func item(_ type: PasteboardType, _ text: String) -> CapturedCopy.Representation {
    CapturedCopy.Representation(type: type, data: Data(text.utf8))
  }

  static let richText = ClipContent(
    items: [[rep(rtf, "{\\rtf1 Hello}"), rep(html, "<b>Hello</b>"), rep(plain, "Hello wORLD")]],
    text: "Hello wORLD")

  @Test func originalWritesEveryItemWithEveryTypeInOrder() {
    let twoFiles = ClipContent(
      items: [
        [Self.rep(Self.fileURL, "file:///a.txt"), Self.rep(Self.plain, "a.txt")],
        [Self.rep(Self.fileURL, "file:///b.png")],
      ],
      text: nil)
    #expect(
      PasteContent.items(for: twoFiles, variant: .original) == [
        CapturedCopy.Item(representations: [
          Self.item(Self.fileURL, "file:///a.txt"), Self.item(Self.plain, "a.txt"),
        ]),
        CapturedCopy.Item(representations: [Self.item(Self.fileURL, "file:///b.png")]),
      ])
    #expect(
      PasteContent.items(for: Self.richText, variant: .original) == [
        CapturedCopy.Item(representations: [
          Self.item(Self.rtf, "{\\rtf1 Hello}"), Self.item(Self.html, "<b>Hello</b>"),
          Self.item(Self.plain, "Hello wORLD"),
        ])
      ])
  }

  /// The own-write marker is added by the writer; a stored copy of it (or
  /// of a never-stored marker, which the store refuses anyway) is not
  /// written back. Dropping the never-stored markers keeps a paste from
  /// telling other clipboard managers to skip it.
  @Test func originalDropsTheOwnWriteAndNeverStoredMarkers() {
    let content = ClipContent(
      items: [
        [
          Self.rep(Self.plain, "hi"), PasteboardRepresentation(type: .toteOwnWrite, data: Data()),
          PasteboardRepresentation(type: .transient, data: Data()),
        ]
      ],
      text: "hi")
    #expect(
      PasteContent.items(for: content, variant: .original) == [
        CapturedCopy.Item(representations: [Self.item(Self.plain, "hi")])
      ])
  }

  @Test func anItemLeftWithNoTypeIsDropped() {
    let content = ClipContent(
      items: [
        [PasteboardRepresentation(type: .toteOwnWrite, data: Data())], [Self.rep(Self.plain, "x")],
      ],
      text: "x")
    #expect(
      PasteContent.items(for: content, variant: .original) == [
        CapturedCopy.Item(representations: [Self.item(Self.plain, "x")])
      ])
  }

  @Test func nothingLeftMeansNothingToWrite() {
    let content = ClipContent(
      items: [[PasteboardRepresentation(type: .toteOwnWrite, data: Data())]], text: nil)
    #expect(PasteContent.items(for: content, variant: .original) == nil)
    #expect(PasteContent.items(for: ClipContent(items: [], text: nil), variant: .original) == nil)
  }

  /// Worked examples, not recomputed with the same Foundation calls.
  static let textCases: [(PasteVariant, String, String)] = [
    (.plainText, "Hello wORLD", "Hello wORLD"),
    (.uppercase, "Hello wORLD", "HELLO WORLD"),
    (.lowercase, "Hello wORLD", "hello world"),
    (.capitalised, "Hello wORLD", "Hello World"),
    (.capitalised, "the quick-brown fox's tail", "The Quick-Brown Fox's Tail"),
    (.uppercase, "straße café", "STRASSE CAFÉ"),
    (.lowercase, "ÉCOLE İ", "école i̇"),
    (.uppercase, "東京 🧳 v1.2", "東京 🧳 V1.2"),
    (.capitalised, "line one\nline two", "Line One\nLine Two"),
  ]

  /// A text variant writes one item with plain text only: rich types would
  /// paste the original formatting and case back.
  @Test(arguments: textCases)
  func textVariantsWritePlainTextOnly(variant: PasteVariant, text: String, written: String) {
    let content = ClipContent(items: [[Self.rep(Self.rtf, "{\\rtf1 x}")]], text: text)
    #expect(
      PasteContent.items(for: content, variant: variant) == [
        CapturedCopy.Item(representations: [Self.item(Self.plain, written)])
      ])
  }

  /// An image or a file has no text, so it has no text variants. An empty
  /// text has nothing to paste.
  @Test(arguments: [PasteVariant.plainText, .uppercase, .lowercase, .capitalised])
  func textVariantsNeedText(variant: PasteVariant) {
    let image = ClipContent(items: [[Self.rep(PasteboardType("public.png"), "PNG")]], text: nil)
    #expect(PasteContent.items(for: image, variant: variant) == nil)
    let empty = ClipContent(items: [[Self.rep(Self.plain, "")]], text: "")
    #expect(PasteContent.items(for: empty, variant: variant) == nil)
  }
}
