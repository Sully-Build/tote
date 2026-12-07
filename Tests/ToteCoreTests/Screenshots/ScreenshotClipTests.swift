import Foundation
import Testing

@testable import ToteCore

@Suite struct ScreenshotClipTests {
  struct Row: Sendable, CustomTestStringConvertible {
    var file: String
    var type: String?
    var testDescription: String { file }
  }

  static let rows: [Row] = [
    Row(file: "Screenshot 2026-12-07 at 01.00.00.png", type: "public.png"),
    Row(file: "Shot.PNG", type: "public.png"),
    Row(file: "shot.jpg", type: "public.jpeg"),
    Row(file: "shot.heic", type: "public.heic"),
    Row(file: "shot.tiff", type: "public.tiff"),
    Row(file: "shot.gif", type: "com.compuserve.gif"),
    Row(file: "shot.pdf", type: "com.adobe.pdf"),
    Row(file: "Screen Recording.mov", type: nil),
    Row(file: "no extension", type: nil),
  ]

  @Test(arguments: rows)
  func aScreenshotFileBecomesAnImageClipOfItsType(_ row: Row) {
    let data = Data([1, 2, 3])
    let clip = ScreenshotClip.newClip(file: URL(fileURLWithPath: "/shots/" + row.file), data: data)

    guard let type = row.type else {
      #expect(clip == nil)
      return
    }
    #expect(
      clip
        == NewClip(
          items: [[.init(type: .init(type), data: data)]], kind: .image, text: nil,
          sourceApp: "com.apple.screenshot.launcher", sourceAppName: "Screenshot",
          isScreenshot: true))
  }

  @Test func anEmptyFileIsNoClip() {
    #expect(ScreenshotClip.newClip(file: URL(fileURLWithPath: "/shots/a.png"), data: Data()) == nil)
  }
}
