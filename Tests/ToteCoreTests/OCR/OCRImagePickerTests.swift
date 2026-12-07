import Foundation
import Testing

@testable import ToteCore

@Suite struct OCRImagePickerTests {
  private static func rep(_ item: Int, _ type: String, _ bytes: Int = 1) -> StoredRepresentation {
    StoredRepresentation(
      item: item, type: .init(type), byteCount: bytes, content: .inline(Data(count: bytes)))
  }

  struct Row: Sendable, CustomTestStringConvertible {
    var name: String
    var reps: [StoredRepresentation]
    /// Index in `reps` of the one OCR should read, or `nil` for none.
    var expected: Int?
    var testDescription: String { name }
  }

  static let rows: [Row] = [
    Row(name: "png alone", reps: [rep(0, "public.png")], expected: 0),
    Row(
      name: "screenshot copied to the clipboard: png beats tiff",
      reps: [rep(0, "public.tiff"), rep(0, "public.png")], expected: 1),
    Row(
      name: "browser Copy Image: html first, then the image",
      reps: [rep(0, "public.html"), rep(0, "public.jpeg"), rep(0, "public.tiff")], expected: 1),
    Row(name: "heic", reps: [rep(0, "public.heic")], expected: 0),
    Row(name: "gif", reps: [rep(0, "com.compuserve.gif")], expected: 0),
    Row(name: "webp", reps: [rep(0, "org.webmproject.webp")], expected: 0),
    Row(name: "bmp", reps: [rep(0, "com.microsoft.bmp")], expected: 0),
    Row(
      name: "pdf only: not an image Vision reads", reps: [rep(0, "com.adobe.pdf")], expected: nil),
    Row(name: "text only", reps: [rep(0, "public.utf8-plain-text")], expected: nil),
    Row(name: "nothing", reps: [], expected: nil),
    Row(
      name: "the first item with an image wins over a better type later",
      reps: [rep(0, "public.utf8-plain-text"), rep(1, "public.tiff"), rep(2, "public.png")],
      expected: 1),
  ]

  @Test(arguments: rows)
  func picksTheImageOCRReads(_ row: Row) {
    let picked = OCRImagePicker.pick(row.reps)
    #expect(picked == row.expected.map { row.reps[$0] })
  }
}
