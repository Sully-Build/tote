import Foundation

@testable import ToteCore

/// Everything the paste fakes saw, in order, so a test can check that the
/// keystroke comes after the write.
@MainActor final class PasteLog {
  enum Entry: Equatable {
    case write([CapturedCopy.Item])
    case keystroke
    /// Cmd+V posted while a Tote window was key: it reaches Tote's panel,
    /// not the app in front, and macOS beeps (B1).
    case keystrokeIntoTote
    case accessPrompt
  }
  var entries: [Entry] = []
  /// Whether a Tote window is key now (`FakeKeyFocus`).
  var toteHoldsKeyFocus = false

  var writes: [[CapturedCopy.Item]] {
    entries.compactMap { if case .write(let items) = $0 { items } else { nil } }
  }
  var keystrokes: Int { entries.count { $0 == .keystroke } }
  var prompts: Int { entries.count { $0 == .accessPrompt } }
}

/// Stands in for the general pasteboard. Never touches NSPasteboard.
@MainActor final class FakePasteboardWriter: PasteboardWriter {
  let log: PasteLog
  var succeeds = true
  init(log: PasteLog) { self.log = log }

  func writeOwn(_ items: [CapturedCopy.Item]) -> Bool {
    log.entries.append(.write(items))
    return succeeds
  }
}

/// Stands in for CGEvent. Never posts a real key event.
@MainActor final class FakePasteKeystroke: PasteKeystroke {
  let log: PasteLog
  init(log: PasteLog) { self.log = log }
  func post() { log.entries.append(log.toteHoldsKeyFocus ? .keystrokeIntoTote : .keystroke) }
}

/// Stands in for the notch windows' key focus. Never touches a window.
@MainActor final class FakeKeyFocus: KeyFocusHolder {
  let log: PasteLog
  let waiters = KeyFocusWaiters()
  init(log: PasteLog, holds: Bool = false) {
    self.log = log
    log.toteHoldsKeyFocus = holds
  }

  var holdsKeyFocus: Bool { log.toteHoldsKeyFocus }

  func whenKeyFocusReleased(_ released: @escaping @MainActor () -> Void)
    -> any NotchCancellable
  {
    waiters.add(released)
  }

  /// The notch panel orders out: no Tote window is key any more.
  func release() {
    log.toteHoldsKeyFocus = false
    waiters.check(holdsKeyFocus: false)
  }

  /// The shelf opens and its panel takes key.
  func take() { log.toteHoldsKeyFocus = true }
}

/// Stands in for the Accessibility permission. Never reads or asks macOS.
@MainActor final class FakeAccessibility: AccessibilityAccess {
  let log: PasteLog
  var isTrusted: Bool
  init(log: PasteLog, trusted: Bool) {
    self.log = log
    self.isTrusted = trusted
  }
  func requestAccess() { log.entries.append(.accessPrompt) }
}

/// A paster on fakes and a manual clock.
@MainActor struct PasteRig {
  let log = PasteLog()
  let writer: FakePasteboardWriter
  let keystroke: FakePasteKeystroke
  let access: FakeAccessibility
  let scheduler = FakeScheduler()
  let focus: FakeKeyFocus
  let paster: Paster
  /// Times the paster gave up waiting for key focus.
  let skipped = Counter()

  @MainActor final class Counter { var value = 0 }

  /// `toteHoldsKey`: the open notch panel is key when the paste starts, as
  /// after a click on a card or Enter in the shelf.
  init(trusted: Bool, toteHoldsKey: Bool = false) {
    writer = FakePasteboardWriter(log: log)
    keystroke = FakePasteKeystroke(log: log)
    access = FakeAccessibility(log: log, trusted: trusted)
    focus = FakeKeyFocus(log: log, holds: toteHoldsKey)
    paster = Paster(
      pasteboard: writer, keystroke: keystroke, accessibility: access, scheduler: scheduler)
    paster.keyFocus = focus
    let skipped = skipped
    paster.onKeystrokeSkipped = { skipped.value += 1 }
  }
}
