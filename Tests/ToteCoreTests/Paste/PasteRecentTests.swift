import Foundation
import Testing

@testable import ToteCore

/// Ctrl+Cmd+digit: paste one of the last 10 clips with no window
/// (DESIGN.md section 2). In-memory store and paste fakes.
@MainActor @Suite struct PasteRecentTests {
  static let plain = PasteboardType("public.utf8-plain-text")

  static func written(_ text: String) -> [CapturedCopy.Item] {
    [CapturedCopy.Item(representations: [.init(type: plain, data: Data(text.utf8))])]
  }

  static func store(clips: Int) throws -> ClipStore {
    let clock = ManualClock()
    let store = try StoreFixtures.inMemoryStore(clock: clock)
    for n in 0..<clips {
      try store.insert(StoreFixtures.text("clip \(n + 1)"))
      clock.advance(seconds: 1)
    }
    return store
  }

  @Test func itPastesTheClipAtThatIndexWithAllItsTypes() throws {
    let rig = PasteRig(trusted: true)
    let store = try Self.store(clips: 3)
    #expect(rig.paster.pasteRecent(index: 0, from: store) == .pasted)
    #expect(rig.paster.pasteRecent(index: 2, from: store) == .pasted)
    #expect(rig.log.writes == [Self.written("clip 3"), Self.written("clip 1")])
  }

  @Test func withoutAccessibilityItCopies() throws {
    let rig = PasteRig(trusted: false)
    let store = try Self.store(clips: 1)
    #expect(rig.paster.pasteRecent(index: 0, from: store) == .copiedNeedsAccessibility)
    #expect(rig.log.writes == [Self.written("clip 1")])
  }

  /// A digit past the end of the history does nothing, and the clipboard
  /// stays as it is.
  @Test func pastTheHistoryNothingIsWritten() throws {
    let rig = PasteRig(trusted: true)
    let store = try Self.store(clips: 2)
    #expect(rig.paster.pasteRecent(index: 2, from: store) == .nothingToPaste)
    #expect(rig.log.entries.isEmpty)
  }

  /// A blob file that went missing: nothing is written, and the host hears
  /// about it.
  @Test func aClipThatCannotBeReadIsReadFailed() throws {
    let rig = PasteRig(trusted: true)
    let blobs = FakeBlobStore()
    let store = try StoreFixtures.inMemoryStore(blobs: blobs)
    try store.insert(StoreFixtures.image(bytes: ClipStore.inlineLimit + 1))
    for hash in blobs.hashes { try blobs.remove(hash: hash) }
    #expect(rig.paster.pasteRecent(index: 0, from: store) == .readFailed)
    #expect(rig.log.entries.isEmpty)
  }
}

/// What the host hears when a paste goes wrong. Never clip content
/// (AGENTS.md rule 7).
@Suite struct PasteResultErrorTests {
  @Test func onlyFailuresBecomeErrors() {
    #expect(
      PasteResult.writeFailed.errorEvent
        == ToteProtocol.ErrorEventMessage(
          code: .internal, message: "paste: could not write the clipboard"))
    #expect(
      PasteResult.readFailed.errorEvent
        == ToteProtocol.ErrorEventMessage(
          code: .internal, message: "paste: could not read the clip from the store"))
    for result in [PasteResult.pasted, .copied, .copiedNeedsAccessibility, .nothingToPaste] {
      #expect(result.errorEvent == nil)
    }
  }

  /// The notch closes after a paste (DESIGN.md section 3), and also when
  /// the paste could only copy: the user now presses ⌘V in the app in
  /// front. It stays open when nothing was written.
  @Test func theNotchClosesWhenSomethingWasWrittenForAPaste() {
    #expect(PasteResult.pasted.closesNotch)
    #expect(PasteResult.copiedNeedsAccessibility.closesNotch)
    for result in [PasteResult.copied, .nothingToPaste, .writeFailed, .readFailed] {
      #expect(!result.closesNotch)
    }
  }
}
