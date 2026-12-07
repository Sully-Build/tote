import AppKit
import Foundation
import Testing

@testable import ToteCore

/// Tests the real `NSPasteboard` adapter on a private pasteboard with a
/// unique name. That pasteboard is not the clipboard: no test here reads or
/// writes `NSPasteboard.general`.
@MainActor @Suite struct SystemPasteboardTests {
  let raw: NSPasteboard
  let pasteboard: SystemPasteboard

  init() {
    raw = NSPasteboard(name: .init("build.sully.tote.tests.\(UUID().uuidString)"))
    pasteboard = SystemPasteboard(raw)
  }

  @Test func readsTypesPerItemAndTheirData() {
    let first = NSPasteboardItem()
    first.setString("bold", forType: .string)
    first.setData(Data("<b>bold</b>".utf8), forType: .html)
    let second = NSPasteboardItem()
    second.setData(Data([1, 2, 3]), forType: .png)
    raw.clearContents()
    raw.writeObjects([first, second])
    defer { raw.releaseGlobally() }

    let types = pasteboard.itemTypes()

    #expect(types?.count == 2)
    #expect(types?[0].contains(PasteboardType(NSPasteboard.PasteboardType.string.rawValue)) == true)
    #expect(types?[0].contains(PasteboardType(NSPasteboard.PasteboardType.html.rawValue)) == true)
    #expect(types?[1] == [PasteboardType(NSPasteboard.PasteboardType.png.rawValue)])
    #expect(
      pasteboard.data(forType: PasteboardType(NSPasteboard.PasteboardType.html.rawValue), itemAt: 0)
        == Data("<b>bold</b>".utf8))
    #expect(
      pasteboard.data(forType: PasteboardType(NSPasteboard.PasteboardType.png.rawValue), itemAt: 1)
        == Data([1, 2, 3]))
  }

  @Test func aMissingItemOrTypeReadsNil() {
    raw.clearContents()
    raw.setString("x", forType: .string)
    defer { raw.releaseGlobally() }

    #expect(pasteboard.data(forType: .png, itemAt: 0) == nil)
    #expect(pasteboard.data(forType: .plainText, itemAt: 5) == nil)
  }

  @Test func aClearedPasteboardHasNoItems() {
    raw.clearContents()
    defer { raw.releaseGlobally() }
    #expect(pasteboard.itemTypes() == [])
  }

  @Test func changeCountFollowsWrites() {
    raw.clearContents()
    defer { raw.releaseGlobally() }
    let before = pasteboard.changeCount
    raw.clearContents()
    raw.setString("x", forType: .string)
    #expect(pasteboard.changeCount > before)
  }

  @Test func ownWritesAreMarkedAndTheWatcherSkipsThem() {
    let sink = RecordingSink()
    let watcher = ClipboardWatcher(
      pasteboard: pasteboard, frontmost: FakeFrontmostApp(), clock: FakeCaptureClock(),
      ticker: FakeTicker(), sink: sink)
    defer { raw.releaseGlobally() }

    pasteboard.writeOwn([
      .init(representations: [.init(type: .plainText, data: Data(utf8: "pasted by Tote"))])
    ])

    #expect(watcher.poll() == .skipped(.ownWrite))
    #expect(
      pasteboard.data(forType: .plainText, itemAt: 0) == Data(utf8: "pasted by Tote"))
  }

  @Test func aCopyWrittenByAnotherAppIsCapturedThroughTheRealAdapter() {
    let sink = RecordingSink()
    let watcher = ClipboardWatcher(
      pasteboard: pasteboard, frontmost: FakeFrontmostApp(), clock: FakeCaptureClock(),
      ticker: FakeTicker(), sink: sink)
    defer { raw.releaseGlobally() }

    raw.clearContents()
    raw.setString("user copy", forType: .string)

    guard case .captured(let copy) = watcher.poll() else {
      Issue.record("expected a capture")
      return
    }
    #expect(copy.items.count == 1)
    #expect(
      copy.items[0].data(for: PasteboardType(NSPasteboard.PasteboardType.string.rawValue))
        == Data(utf8: "user copy"))
  }

  @Test(arguments: [
    [] as [CapturedCopy.Item],
    [.init(representations: [])] as [CapturedCopy.Item],
  ])
  func writeOwnRefusesNothingToWriteAndLeavesThePasteboardAlone(items: [CapturedCopy.Item]) {
    raw.clearContents()
    raw.setString("keep me", forType: .string)
    defer { raw.releaseGlobally() }
    let before = pasteboard.changeCount

    #expect(pasteboard.writeOwn(items) == false)
    #expect(pasteboard.changeCount == before)
    #expect(raw.string(forType: .string) == "keep me")
  }
}

/// Pasteboard privacy in the real adapter. Only a private pasteboard is read
/// here: macOS reports `.alwaysAllow` for every pasteboard but the general
/// one, so the general one's state can only be checked by hand (see the S17
/// probe script).
@MainActor @Suite struct SystemPasteboardAccessTests {
  @Test func aPrivatePasteboardIsAlwaysAllowed() {
    let raw = NSPasteboard(name: .init("build.sully.tote.tests.\(UUID().uuidString)"))
    defer { raw.releaseGlobally() }

    #expect(SystemPasteboard(raw).accessBehavior == .alwaysAllow)
  }

  @available(macOS 15.4, *)
  @Test(arguments: [
    (NSPasteboard.AccessBehavior.default, PasteboardAccessBehavior.default),
    (.ask, .ask),
    (.alwaysAllow, .alwaysAllow),
    (.alwaysDeny, .alwaysDeny),
  ])
  func eachAppKitBehaviorMapsToTheSameState(
    appKit: NSPasteboard.AccessBehavior, expected: PasteboardAccessBehavior
  ) {
    #expect(PasteboardAccessBehavior(appKit) == expected)
  }

  /// A state a later macOS adds is not known to be safe to read in the
  /// background, so it is treated like `.default`: nothing is read.
  @available(macOS 15.4, *)
  @Test func anUnknownAppKitBehaviorIsNotReadInTheBackground() throws {
    // An imported C enum accepts any raw value, as a newer macOS could send.
    let future = try #require(NSPasteboard.AccessBehavior(rawValue: 99))
    #expect(PasteboardAccessBehavior(future) == .default)
    #expect(PasteboardAccess(PasteboardAccessBehavior(future)) == .needsAccess)
  }
}
