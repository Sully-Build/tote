// Makes the OCR test fixtures in Tests/ToteCoreTests/Fixtures/.
// Run from the repo root:  swift scripts/make-ocr-fixtures.swift
// Then move the two PNG files into Tests/ToteCoreTests/Fixtures/.
// The images are drawn here, not taken from the screen, so the tests never
// need Screen Recording.
import CoreGraphics
import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers

func render(_ lines: [String], to path: String, width: Int = 900, height: Int = 260) {
  let space = CGColorSpace(name: CGColorSpace.sRGB)!
  let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
    space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
  ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
  ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
  let font = CTFontCreateWithName("Helvetica" as CFString, 44, nil)
  var y = CGFloat(height) - 80
  for line in lines {
    let attr = NSAttributedString(string: line, attributes: [
      NSAttributedString.Key(kCTFontAttributeName as String): font,
      NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(red: 0, green: 0, blue: 0, alpha: 1),
    ])
    let ctLine = CTLineCreateWithAttributedString(attr)
    ctx.textPosition = CGPoint(x: 40, y: y)
    CTLineDraw(ctLine, ctx)
    y -= 80
  }
  let image = ctx.makeImage()!
  let dest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: path) as CFURL, UTType.png.identifier as CFString, 1, nil)!
  CGImageDestinationAddImage(dest, image, nil)
  CGImageDestinationFinalize(dest)
}
render(["Invoice number 48213", "Shipped to Lisbon"], to: "ocr-two-lines.png")
render([], to: "ocr-blank.png", width: 200, height: 120)
