import Foundation
import Testing

@testable import ToteCore

/// The paste decision (BUILD_PLAN S8): write the clip marked as own, then
/// Cmd+V with Accessibility; without it, copy only and report
/// `needsAccessibility` (DESIGN.md decision 15). All on fakes: no test
/// writes the general pasteboard, posts a key event or reads a permission.
@MainActor @Suite struct PasterTests {
  static let plain = PasteboardType("public.utf8-plain-text")
  static let text = ClipContent(
    items: [[PasteboardRepresentation(type: plain, data: Data("hello".utf8))]], text: "hello")
  static let image = ClipContent(
    items: [[PasteboardRepresentation(type: PasteboardType("public.png"), data: Data([1, 2]))]],
    text: nil)
  static let written = [
    CapturedCopy.Item(representations: [.init(type: plain, data: Data("hello".utf8))])
  ]

  @Test func withAccessibilityItWritesThenSendsCmdVAfterTheDelay() {
    let rig = PasteRig(trusted: true)
    #expect(rig.paster.perform(.paste, content: Self.text, variant: .original) == .pasted)
    #expect(rig.log.entries == [.write(Self.written)])
    // The notch closes first and gives key focus back to the app in front;
    // Cmd+V sent before that would go to Tote's panel.
    rig.scheduler.advance(by: Paster.keystrokeDelay - .milliseconds(1))
    #expect(rig.log.keystrokes == 0)
    rig.scheduler.advance(by: .milliseconds(1))
    #expect(rig.log.entries == [.write(Self.written), .keystroke])
    #expect(rig.paster.needsAccessibility == false)
  }

  @Test func withoutAccessibilityItCopiesOnlyAndReportsIt() {
    let rig = PasteRig(trusted: false)
    #expect(
      rig.paster.perform(.paste, content: Self.text, variant: .original)
        == .copiedNeedsAccessibility)
    rig.scheduler.advance(by: .seconds(5))
    #expect(rig.log.writes == [Self.written])
    #expect(rig.log.keystrokes == 0)
    #expect(rig.paster.needsAccessibility)
  }

  /// DESIGN.md section 6: Accessibility is asked for on the first paste.
  /// Asking on every paste would put the macOS alert up again and again.
  @Test func theFirstPasteWithoutAccessibilityAsksOnce() {
    let rig = PasteRig(trusted: false)
    #expect(rig.log.prompts == 0)
    rig.paster.perform(.paste, content: Self.text, variant: .original)
    rig.paster.perform(.paste, content: Self.text, variant: .uppercase)
    rig.paster.perform(.paste, content: Self.text, variant: .original)
    #expect(rig.log.prompts == 1)
    #expect(rig.log.entries.first == .write(Self.written))
  }

  @Test func needsAccessibilityClearsOnceItIsGranted() {
    let rig = PasteRig(trusted: false)
    rig.paster.perform(.paste, content: Self.text, variant: .original)
    #expect(rig.paster.needsAccessibility)
    rig.access.isTrusted = true
    #expect(rig.paster.needsAccessibility == false)
    #expect(rig.paster.perform(.paste, content: Self.text, variant: .original) == .pasted)
    rig.access.isTrusted = false
    #expect(rig.paster.needsAccessibility == false, "no paste has failed since the grant")
  }

  /// Copy (⌘C, or the click setting "copy") never needs a permission.
  @Test(arguments: [true, false])
  func copyWritesAndNeverSendsKeysOrAsks(trusted: Bool) {
    let rig = PasteRig(trusted: trusted)
    #expect(rig.paster.perform(.copy, content: Self.text, variant: .original) == .copied)
    rig.scheduler.advance(by: .seconds(5))
    #expect(rig.log.entries == [.write(Self.written)])
    #expect(rig.paster.needsAccessibility == false)
  }

  /// A text variant of an image has nothing to write. The user's clipboard
  /// stays as it is, and nothing is pasted.
  @Test(arguments: [true, false])
  func nothingToPasteLeavesTheClipboardAlone(trusted: Bool) {
    let rig = PasteRig(trusted: trusted)
    #expect(
      rig.paster.perform(.paste, content: Self.image, variant: .plainText) == .nothingToPaste)
    rig.scheduler.advance(by: .seconds(5))
    #expect(rig.log.entries.isEmpty)
    #expect(rig.paster.needsAccessibility == false)
  }

  /// A failed write may leave the clipboard empty; Cmd+V would paste
  /// nothing or the wrong thing, so no key is sent and no prompt shown.
  @Test(arguments: [true, false])
  func aFailedWriteSendsNoKeyAndAsksNothing(trusted: Bool) {
    let rig = PasteRig(trusted: trusted)
    rig.writer.succeeds = false
    #expect(rig.paster.perform(.paste, content: Self.text, variant: .original) == .writeFailed)
    rig.scheduler.advance(by: .seconds(5))
    #expect(rig.log.keystrokes == 0)
    #expect(rig.log.prompts == 0)
    #expect(rig.paster.needsAccessibility == false)
  }

  /// Two pastes inside the delay: the clipboard holds the second clip, so
  /// one Cmd+V is sent, not two (two would paste the second clip twice).
  @Test func aSecondPasteInsideTheDelaySendsOneCmdV() {
    let rig = PasteRig(trusted: true)
    rig.paster.perform(.paste, content: Self.text, variant: .original)
    rig.scheduler.advance(by: Paster.keystrokeDelay / 2)
    rig.paster.perform(.paste, content: Self.text, variant: .uppercase)
    rig.scheduler.advance(by: .seconds(5))
    #expect(rig.log.keystrokes == 1)
    #expect(rig.log.entries.last == .keystroke)
  }

  /// A copy made while a paste waits for its Cmd+V replaces what is on the
  /// clipboard; the waiting Cmd+V would paste the copy instead.
  @Test func aCopyInsideTheDelayCancelsTheWaitingCmdV() {
    let rig = PasteRig(trusted: true)
    rig.paster.perform(.paste, content: Self.text, variant: .original)
    rig.paster.perform(.copy, content: Self.text, variant: .lowercase)
    rig.scheduler.advance(by: .seconds(5))
    #expect(rig.log.keystrokes == 0)
  }
}
