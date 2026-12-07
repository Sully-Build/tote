import Foundation
import Testing

@testable import ToteCore

/// What a dragged card offers to the app it is dropped on (BUILD_PLAN S13:
/// text, rich text, image, file URL, colour, with the original types).
@Suite struct DragPlanTests {
  static let plain = PasteboardType("public.utf8-plain-text")
  static let rtf = PasteboardType("public.rtf")
  static let html = PasteboardType("public.html")
  static let png = PasteboardType("public.png")
  static let tiff = PasteboardType("public.tiff")
  static let jpeg = PasteboardType("public.jpeg")
  static let fileURL = PasteboardType("public.file-url")
  static let cocoaColor = PasteboardType("com.apple.cocoa.pasteboard.color")
  static let blobURL = URL(fileURLWithPath: "/data/blobs/abc123")

  static func inline(_ item: Int, _ type: PasteboardType, _ text: String) -> StoredRepresentation {
    StoredRepresentation(
      item: item, type: type, byteCount: text.utf8.count, content: .inline(Data(text.utf8)))
  }

  static func blob(_ item: Int, _ type: PasteboardType, url: URL = blobURL)
    -> StoredRepresentation
  {
    StoredRepresentation(
      item: item, type: type, byteCount: 1_000_000, content: .blob(hash: "abc123", url: url))
  }

  static func bytes(_ type: PasteboardType, _ text: String) -> DragRepresentation {
    DragRepresentation(type: type, data: .bytes(Data(text.utf8)))
  }

  struct Case: CustomTestStringConvertible, Sendable {
    var name: String
    var kind: ClipKind
    var text: String?
    var isScreenshot = false
    var stored: [StoredRepresentation]
    var expected: DragPlan?
    var testDescription: String { name }
  }

  static let cases: [Case] = [
    Case(
      name: "plain text keeps its one type", kind: .text, text: "hello",
      stored: [inline(0, plain, "hello")],
      expected: DragPlan(items: [DragItem(representations: [bytes(plain, "hello")])])),
    Case(
      name: "rich text keeps every type in pasteboard order", kind: .text, text: "hi",
      stored: [
        inline(0, rtf, "{\\rtf1 hi}"), inline(0, html, "<b>hi</b>"), inline(0, plain, "hi"),
      ],
      expected: DragPlan(items: [
        DragItem(representations: [
          bytes(rtf, "{\\rtf1 hi}"), bytes(html, "<b>hi</b>"), bytes(plain, "hi"),
        ])
      ])),
    Case(
      name: "a large text is offered by its blob path, not its bytes", kind: .text, text: "long",
      stored: [blob(0, plain)],
      expected: DragPlan(items: [
        DragItem(representations: [DragRepresentation(type: plain, data: .blob(blobURL))])
      ])),
    Case(
      name: "Tote's own-write marker is not offered; the source marker is", kind: .text,
      text: "hi",
      stored: [
        inline(0, plain, "hi"), inline(0, .toteOwnWrite, ""),
        inline(0, .source, "com.example.notes"),
      ],
      expected: DragPlan(items: [
        DragItem(representations: [bytes(plain, "hi"), bytes(.source, "com.example.notes")])
      ])),
    Case(
      name: "an image gets its data types and a file promise", kind: .image, text: nil,
      stored: [blob(0, png)],
      expected: DragPlan(items: [
        DragItem(
          representations: [DragRepresentation(type: png, data: .blob(blobURL))],
          filePromise: DragFilePromise(fileType: png, fileName: "Image.png", data: .blob(blobURL)))
      ])),
    Case(
      name: "the promise prefers PNG over TIFF, whatever the order", kind: .image, text: nil,
      stored: [inline(0, tiff, "T"), inline(0, png, "P")],
      expected: DragPlan(items: [
        DragItem(
          representations: [bytes(tiff, "T"), bytes(png, "P")],
          filePromise: DragFilePromise(
            fileType: png, fileName: "Image.png", data: .bytes(Data("P".utf8))))
      ])),
    Case(
      name: "a TIFF only image promises a TIFF file", kind: .image, text: nil,
      stored: [inline(0, tiff, "T")],
      expected: DragPlan(items: [
        DragItem(
          representations: [bytes(tiff, "T")],
          filePromise: DragFilePromise(
            fileType: tiff, fileName: "Image.tiff", data: .bytes(Data("T".utf8))))
      ])),
    Case(
      name: "a JPEG promises a .jpeg file", kind: .image, text: nil,
      stored: [inline(0, jpeg, "J")],
      expected: DragPlan(items: [
        DragItem(
          representations: [bytes(jpeg, "J")],
          filePromise: DragFilePromise(
            fileType: jpeg, fileName: "Image.jpeg", data: .bytes(Data("J".utf8))))
      ])),
    Case(
      name: "a screenshot is promised as Screenshot.png", kind: .image, text: nil,
      isScreenshot: true, stored: [blob(0, png)],
      expected: DragPlan(items: [
        DragItem(
          representations: [DragRepresentation(type: png, data: .blob(blobURL))],
          filePromise: DragFilePromise(
            fileType: png, fileName: "Screenshot.png", data: .blob(blobURL)))
      ])),
    Case(
      name: "two images in one copy get two different file names", kind: .image, text: nil,
      stored: [inline(0, png, "A"), inline(1, png, "B")],
      expected: DragPlan(items: [
        DragItem(
          representations: [bytes(png, "A")],
          filePromise: DragFilePromise(
            fileType: png, fileName: "Image.png", data: .bytes(Data("A".utf8)))),
        DragItem(
          representations: [bytes(png, "B")],
          filePromise: DragFilePromise(
            fileType: png, fileName: "Image 2.png", data: .bytes(Data("B".utf8)))),
      ])),
    Case(
      name: "an image copied from a file is offered as that file, no promise", kind: .file,
      text: nil,
      stored: [inline(0, fileURL, "file:///Users/me/photo.png"), inline(0, png, "P")],
      expected: DragPlan(items: [
        DragItem(representations: [
          bytes(fileURL, "file:///Users/me/photo.png"), bytes(png, "P"),
        ])
      ])),
    Case(
      name: "three files stay three items", kind: .file, text: nil,
      stored: [
        inline(0, fileURL, "file:///a.txt"), inline(1, fileURL, "file:///b.txt"),
        inline(2, fileURL, "file:///c.txt"),
      ],
      expected: DragPlan(items: [
        DragItem(representations: [bytes(fileURL, "file:///a.txt")]),
        DragItem(representations: [bytes(fileURL, "file:///b.txt")]),
        DragItem(representations: [bytes(fileURL, "file:///c.txt")]),
      ])),
    Case(
      name: "a colour also offers a colour value after its text", kind: .color, text: "#FF8000",
      stored: [inline(0, plain, "#FF8000")],
      expected: DragPlan(items: [
        DragItem(representations: [
          bytes(plain, "#FF8000"),
          DragRepresentation(
            type: cocoaColor,
            data: .color(DetectedColor(red: 1, green: 128.0 / 255, blue: 0, alpha: 1))),
        ])
      ])),
    Case(
      name: "a colour that already has a colour value gets no second one", kind: .color,
      text: "#FF8000",
      stored: [inline(0, plain, "#FF8000"), inline(0, cocoaColor, "archived")],
      expected: DragPlan(items: [
        DragItem(representations: [bytes(plain, "#FF8000"), bytes(cocoaColor, "archived")])
      ])),
    Case(
      name: "a colour clip whose text does not parse is only text", kind: .color, text: "bluish",
      stored: [inline(0, plain, "bluish")],
      expected: DragPlan(items: [DragItem(representations: [bytes(plain, "bluish")])])),
    Case(
      name: "colour-like text in a text clip stays text", kind: .text, text: "#FF8000",
      stored: [inline(0, plain, "#FF8000")],
      expected: DragPlan(items: [DragItem(representations: [bytes(plain, "#FF8000")])])),
    Case(
      name: "an item with only Tote's marker is dropped", kind: .text, text: "hi",
      stored: [inline(0, plain, "hi"), inline(1, .toteOwnWrite, "")],
      expected: DragPlan(items: [DragItem(representations: [bytes(plain, "hi")])])),
    Case(
      name: "nothing to offer is no drag", kind: .text, text: nil,
      stored: [inline(0, .toteOwnWrite, "")], expected: nil),
    Case(name: "no types is no drag", kind: .text, text: nil, stored: [], expected: nil),
  ]

  @Test(arguments: cases)
  func plan(_ c: Case) {
    let plan = DragPlanner.plan(
      kind: c.kind, text: c.text, isScreenshot: c.isScreenshot, representations: c.stored)
    #expect(plan == c.expected)
  }

  @Test func aCopyOfMoreItemsThanTheLimitIsNotDragged() {
    let atLimit = (0..<DragPlanner.itemLimit).map {
      Self.inline($0, Self.fileURL, "file:///f\($0)")
    }
    #expect(
      DragPlanner.plan(kind: .file, text: nil, isScreenshot: false, representations: atLimit)?
        .items.count == DragPlanner.itemLimit)
    let overLimit = atLimit + [Self.inline(DragPlanner.itemLimit, Self.fileURL, "file:///last")]
    #expect(
      DragPlanner.plan(kind: .file, text: nil, isScreenshot: false, representations: overLimit)
        == nil)
  }

  /// A colour clip's text is short (detection only gives the kind to short
  /// text), but the planner must not trust that: 8 MB of text is not
  /// scanned.
  @Test func aHugeColourTextIsNotParsed() {
    let huge = "#FF8000" + String(repeating: " ", count: 8_000_000)
    let plan = expectWithinBudget(.milliseconds(250)) {
      DragPlanner.plan(
        kind: .color, text: huge, isScreenshot: false,
        representations: [Self.inline(0, Self.plain, "x")])
    }
    #expect(plan?.items.first?.representations.count == 1)
  }
}
