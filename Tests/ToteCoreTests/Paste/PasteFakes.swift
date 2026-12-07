import Foundation

@testable import ToteCore

/// Everything the paste fakes saw, in order, so a test can check that the
/// keystroke comes after the write.
@MainActor final class PasteLog {
  enum Entry: Equatable {
    case write([CapturedCopy.Item])
    case keystroke
    case accessPrompt
  }
  var entries: [Entry] = []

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
  func post() { log.entries.append(.keystroke) }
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
  let paster: Paster

  init(trusted: Bool) {
    writer = FakePasteboardWriter(log: log)
    keystroke = FakePasteKeystroke(log: log)
    access = FakeAccessibility(log: log, trusted: trusted)
    paster = Paster(
      pasteboard: writer, keystroke: keystroke, accessibility: access, scheduler: scheduler)
  }
}
