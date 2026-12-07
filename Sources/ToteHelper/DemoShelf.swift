import AppKit
import Foundation
import ToteCore
import os

/// Sample clips for `--notch-demo`, so a person can try the shelf on real
/// hardware without Tote reading their clipboard. The store lives in a new
/// temp folder; nothing here reads or writes the real clipboard. The live
/// helper feeds the shelf from its own store in the wiring slice (W1).
enum DemoShelf {
  static func makeStore() throws -> ClipStore {
    let folder = FileManager.default.temporaryDirectory
      .appendingPathComponent("tote-notch-demo-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    // Each sample is stored as if copied some minutes or days ago.
    let clock = OSAllocatedUnfairLock(initialState: Date())
    let store = try ClipStore(dataDir: folder, now: { clock.withLock { $0 } })
    let now = Date()
    for sample in samples.reversed() {
      clock.withLock { $0 = now.addingTimeInterval(-sample.age) }
      let clip = try store.insert(sample.clip)
      if sample.favourite { try store.setFavourite(true, clipID: clip.clip.id) }
    }
    _ = try store.createCategory(name: "Brand", color: .teal)
    _ = try store.createCategory(name: "Snippets")
    return store
  }

  /// Host actions as DESIGN.md section 5 lists Sully's. "Send to chat" is
  /// also a card button (item R1).
  static let hostActions = [
    ShelfHostAction(
      id: "send-to-chat", label: "Send to chat", kinds: nil, symbol: "bubble.left",
      isCardButton: true),
    ShelfHostAction(id: "quick-note", label: "Quick note", kinds: [.text, .image]),
  ]

  /// Never remembers "Got it", so every demo run shows the notice.
  struct UnseenLedger: NoticeLedger {
    func hasSeenFirstRunNotice() -> Bool { false }
    func markFirstRunNoticeSeen() {}
  }

  private struct Sample {
    let clip: NewClip
    let age: TimeInterval
    var favourite = false
  }

  private static func text(_ text: String, _ kind: ClipKind, app: String, name: String) -> NewClip {
    NewClip(
      items: [
        [
          PasteboardRepresentation(
            type: PasteboardType("public.utf8-plain-text"), data: Data(text.utf8))
        ]
      ],
      kind: kind, text: text, sourceApp: app, sourceAppName: name)
  }

  private static var samples: [Sample] {
    [
      Sample(clip: text("#E07A5F", .color, app: "com.apple.Safari", name: "Safari"), age: 60),
      Sample(
        clip: text(
          "Ship the shelf on Friday.\nThen the preview panel, then drag-out.", .text,
          app: "com.apple.Notes", name: "Notes"), age: 240),
      Sample(
        clip: text(
          "https://github.com/Sully-Build/tote", .link, app: "com.apple.Safari", name: "Safari"),
        age: 900),
      Sample(clip: image(), age: 3_000),
      Sample(
        clip: text(
          "func greet(_ name: String) -> String {\n  \"Hello, \\(name)\"\n}", .code,
          app: "com.apple.dt.Xcode", name: "Xcode"), age: 86_400),
      Sample(clip: files(), age: 90_000),
      Sample(
        clip: text(
          "{\n  \"name\": \"Tote\",\n  \"version\": 1\n}", .json, app: "com.apple.TextEdit",
          name: "TextEdit"), age: 4 * 86_400),
      Sample(
        clip: text("#3D405B", .color, app: "com.apple.Safari", name: "Safari"), age: 5 * 86_400,
        favourite: true),
    ]
  }

  private static func files() -> NewClip {
    let names = ["Quarterly report.pdf", "Notes.txt"]
    return NewClip(
      items: names.map { name in
        [
          PasteboardRepresentation(
            type: PasteboardType("public.file-url"),
            data: Data(URL(fileURLWithPath: "/tmp/\(name)").absoluteString.utf8))
        ]
      }, kind: .file, text: nil, sourceApp: "com.apple.finder", sourceAppName: "Finder")
  }

  /// A sky gradient over a dark hill, drawn in code.
  private static func image() -> NewClip {
    let width = 1_200
    let height = 800
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    let context = CGContext(
      data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let sky = CGGradient(
      colorsSpace: space,
      colors: [
        CGColor(srgbRed: 0.98, green: 0.62, blue: 0.35, alpha: 1),
        CGColor(srgbRed: 0.33, green: 0.38, blue: 0.78, alpha: 1),
      ] as CFArray, locations: [0, 1])!
    context.drawLinearGradient(sky, start: .zero, end: CGPoint(x: 0, y: height), options: [])
    context.setFillColor(CGColor(srgbRed: 0.12, green: 0.2, blue: 0.16, alpha: 1))
    context.fillEllipse(in: CGRect(x: -200, y: -550, width: 1_600, height: 900))
    let png = NSBitmapImageRep(cgImage: context.makeImage()!)
      .representation(using: .png, properties: [:])!
    return NewClip(
      items: [[PasteboardRepresentation(type: PasteboardType("public.png"), data: png)]],
      kind: .image, text: nil,
      sourceApp: "com.apple.screencaptureui", sourceAppName: "Screenshot")
  }
}
