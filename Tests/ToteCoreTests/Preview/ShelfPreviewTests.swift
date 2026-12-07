import CoreGraphics
import Foundation
import Testing

@testable import ToteCore

/// What the preview panel draws for each kind (BUILD_PLAN S11: type chip,
/// large preview, details per type, move to category). The view makes no
/// choice of its own.
@Suite struct ShelfPreviewTests {
  static let now = Date(timeIntervalSince1970: 1_800_000_000)
  static let categories = [
    ClipCategory(id: 1, name: "Brand", position: 0),
    ClipCategory(id: 2, name: "Replies", position: 1),
  ]

  static func card(_ kind: ClipKind, _ text: String?, fileNames: [String] = []) -> ShelfCard {
    let clip = Clip(
      id: 7, contentHash: "h7", kind: kind, text: text, ocrText: nil, sourceApp: nil,
      sourceAppName: nil, copiedAt: now, isPinned: false, isFavourite: false,
      isScreenshot: false)
    return ShelfCard(
      ShelfItem(clip: clip, fileNames: fileNames, fileCount: fileNames.count), now: now,
      slot: nil)
  }

  static func preview(
    _ card: ShelfCard, _ detail: ClipPreviewDetail?, failed: Bool = false,
    categories: [ClipCategory] = categories
  ) -> ShelfPreview {
    ShelfPreview(card: card, detail: detail, failed: failed, categories: categories)
  }

  static func row(_ label: String, _ value: String, mono: Bool = false) -> PreviewDetailRow {
    PreviewDetailRow(label: label, value: value, monospaced: mono)
  }

  // MARK: type chip

  static let typeTitles: [(ClipKind, [String], String)] = [
    (.text, [], "Text"), (.code, [], "Code"), (.json, [], "JSON"), (.link, [], "Link"),
    (.image, [], "Image"), (.color, [], "Color"), (.file, ["a.txt"], "File"),
    (.file, ["a.txt", "b.txt"], "Files"),
  ]

  @Test(arguments: typeTitles)
  func theTypeChipNamesTheKind(_ kind: ClipKind, _ files: [String], _ title: String) {
    let preview = Self.preview(Self.card(kind, nil, fileNames: files), nil)
    #expect(preview.typeTitle == title)
    #expect(preview.kind == kind)
    #expect(preview.id == 7)
  }

  // MARK: text

  @Test func textShowsItsTextAndCharacterCount() {
    let preview = Self.preview(
      Self.card(.text, "Hello"),
      ClipPreviewDetail(text: "\n  Hello there\n\n", textLength: 16))
    #expect(preview.body == .text("Hello there"))
    #expect(preview.details == [Self.row("Characters", "16")])
    #expect(preview.note == nil)
  }

  @Test func longTextSaysHowMuchItShows() {
    let preview = Self.preview(
      Self.card(.text, "x"),
      ClipPreviewDetail(text: String(repeating: "x", count: 10_000), textLength: 1_234_567))
    #expect(preview.details == [Self.row("Characters", "1,234,567")])
    #expect(preview.note == "Showing the first 10,000 of 1,234,567 characters.")
  }

  @Test func codeKeepsItsIndentationAndJSONToo() {
    let code = "\n\nfunc a() {\n    return 1\n}\n\n"
    let codePreview = Self.preview(
      Self.card(.code, code), ClipPreviewDetail(text: code, textLength: 30))
    #expect(codePreview.body == .code("func a() {\n    return 1\n}"))
    let json = Self.preview(
      Self.card(.json, "{}"), ClipPreviewDetail(text: "  {\n  \"a\": 1\n}", textLength: 14))
    #expect(json.body == .code("  {\n  \"a\": 1\n}"))
    #expect(json.details == [Self.row("Characters", "14")])
  }

  // MARK: link

  @Test func aLinkShowsItsAddressTitleAndDomain() {
    let address = "https://www.example.com/docs/start?x=1"
    let preview = Self.preview(
      Self.card(.link, address),
      ClipPreviewDetail(text: address, textLength: 38, linkTitle: "Getting started"))
    #expect(preview.body == .link(address: address, domain: "example.com"))
    #expect(
      preview.details == [Self.row("Title", "Getting started"), Self.row("Domain", "example.com")])
  }

  @Test func aLinkWithoutTitleOrHostShowsWhatItHas() {
    let preview = Self.preview(
      Self.card(.link, "mailto:ana"), ClipPreviewDetail(text: "mailto:ana", textLength: 10))
    #expect(preview.body == .link(address: "mailto:ana", domain: nil))
    #expect(preview.details == [])
  }

  // MARK: colour

  @Test func aColourShowsItsSwatchAndFourFormats() {
    let preview = Self.preview(
      Self.card(.color, "#E07A5F"), ClipPreviewDetail(text: "#E07A5F", textLength: 7))
    #expect(
      preview.body
        == .color(ShelfColor(red: 224 / 255, green: 122 / 255, blue: 95 / 255)))
    #expect(
      preview.details == [
        Self.row("Copied", "#E07A5F", mono: true),
        Self.row("HEX", "#E07A5F", mono: true),
        Self.row("RGB", "rgb(224, 122, 95)", mono: true),
        Self.row("CMYK", "cmyk(0%, 46%, 58%, 12%)", mono: true),
        Self.row("HSL", "hsl(13, 68%, 63%)", mono: true),
      ])
  }

  @Test func aColourInRGBTextGetsTheSameRows() {
    let preview = Self.preview(
      Self.card(.color, "rgb(224, 122, 95)"),
      ClipPreviewDetail(text: "rgb(224, 122, 95)", textLength: 17))
    #expect(preview.details.map(\.label) == ["Copied", "HEX", "RGB", "CMYK", "HSL"])
    #expect(preview.details[1].value == "#E07A5F")
  }

  @Test func aColourThatDoesNotParseShowsOnlyTheText() {
    let preview = Self.preview(
      Self.card(.color, "brand blue"), ClipPreviewDetail(text: "brand blue", textLength: 10))
    #expect(preview.body == .color(nil))
    #expect(preview.details == [Self.row("Copied", "brand blue", mono: true)])
  }

  // MARK: image and OCR

  static let picture = PreviewPicture(
    image: nil, pixelWidth: 2_880, pixelHeight: 1_800, byteCount: 1_240_000)

  @Test func anImageShowsResolutionAndSize() {
    let preview = Self.preview(
      Self.card(.image, nil), ClipPreviewDetail(ocrState: .done, picture: Self.picture))
    #expect(preview.body == .image(nil, text: nil))
    #expect(
      preview.details == [
        Self.row("Resolution", "2880 × 1800 px"), Self.row("Size", "1.2 MB"),
      ])
  }

  @Test func anImageWithOCRTextShowsTheTextAndItsLength() {
    let preview = Self.preview(
      Self.card(.image, nil),
      ClipPreviewDetail(
        ocrText: "Total due\n$42.00", ocrLength: 16, ocrState: .done, picture: Self.picture))
    #expect(preview.body == .image(nil, text: "Total due\n$42.00"))
    #expect(preview.details.last == Self.row("Text found", "16 characters"))
  }

  @Test func longOCRTextSaysHowMuchItShows() {
    let preview = Self.preview(
      Self.card(.image, nil),
      ClipPreviewDetail(
        ocrText: String(repeating: "y", count: 10_000), ocrLength: 20_000, ocrState: .done,
        picture: Self.picture))
    #expect(preview.note == "Showing the first 10,000 of 20,000 characters of the text found.")
  }

  @Test(arguments: [(OCRState?.some(.pending), "Reading…"), (.failed, "Could not read")])
  func anImageSaysWhereOCRIs(_ state: OCRState?, _ value: String) {
    let preview = Self.preview(
      Self.card(.image, nil), ClipPreviewDetail(ocrState: state, picture: Self.picture))
    #expect(preview.details.last == Self.row("Text found", value))
  }

  @Test func anImageWithoutAStoredPictureHasNoSizeRows() {
    let preview = Self.preview(Self.card(.image, nil), ClipPreviewDetail(ocrState: .done))
    #expect(preview.body == .image(nil, text: nil))
    #expect(preview.details == [])
  }

  // MARK: files

  @Test func filesListTheirNamesCountAndFolder() {
    let preview = Self.preview(
      Self.card(.file, nil, fileNames: ["a.txt", "b.txt"]),
      ClipPreviewDetail(fileNames: ["a.txt", "b.txt"], fileCount: 2, folder: "/Users/ana"))
    #expect(preview.body == .files(names: ["a.txt", "b.txt"], more: nil))
    #expect(preview.details == [Self.row("Files", "2"), Self.row("Folder", "/Users/ana")])
  }

  @Test func manyFilesSayHowManyMore() {
    let names = (0..<50).map { "f\($0)" }
    let preview = Self.preview(
      Self.card(.file, nil, fileNames: ["f0"]),
      ClipPreviewDetail(fileNames: names, fileCount: 1_200))
    #expect(preview.body == .files(names: names, more: "and 1,150 more"))
    #expect(preview.details == [Self.row("Files", "1,200")])
  }

  @Test func filesPastTheCountCapSayPlus() {
    let names = (0..<50).map { "f\($0)" }
    let preview = Self.preview(
      Self.card(.file, nil, fileNames: ["f0"]),
      ClipPreviewDetail(fileNames: names, fileCount: PreviewLimits.fileCountCap + 1))
    #expect(preview.body == .files(names: names, more: "and 9,950+ more"))
    #expect(preview.details == [Self.row("Files", "10,000+")])
  }

  // MARK: loading, failed, categories

  @Test func beforeTheDetailsArriveTheBodyIsLoadingAndCategoriesAreLocked() {
    let preview = Self.preview(Self.card(.text, "Hi"), nil)
    #expect(preview.body == .loading)
    #expect(preview.details == [])
    #expect(!preview.canMoveToCategory)
    #expect(preview.typeTitle == "Text")
  }

  @Test func aFailedLoadSaysSo() {
    let preview = Self.preview(Self.card(.text, "Hi"), nil, failed: true)
    #expect(preview.body == .failed)
    #expect(!preview.canMoveToCategory)
  }

  @Test func categoriesInShelfOrderWithTheClipsMarked() {
    let preview = Self.preview(
      Self.card(.text, "Hi"), ClipPreviewDetail(text: "Hi", textLength: 2, categoryIDs: [2]),
      categories: Self.categories.reversed())
    #expect(
      preview.categories == [
        PreviewCategory(id: 1, name: "Brand", isMember: false),
        PreviewCategory(id: 2, name: "Replies", isMember: true),
      ])
    #expect(preview.canMoveToCategory)
  }

  @Test func withNoCategoriesThereIsNothingToMoveTo() {
    let preview = Self.preview(
      Self.card(.text, "Hi"), ClipPreviewDetail(text: "Hi", textLength: 2), categories: [])
    #expect(!preview.canMoveToCategory)
  }
}
