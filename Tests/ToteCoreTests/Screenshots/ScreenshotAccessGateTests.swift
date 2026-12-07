import Foundation
import Testing

@testable import ToteCore

/// When Tote reads the screenshot folder to learn whether macOS lets it
/// (R11, questions.md Q10 and Q11). Table test on the pure decision: each
/// row is a list of events and what the last one must do. No file system.
@Suite struct ScreenshotAccessGateTests {
  typealias Gate = ScreenshotAccessGate
  static let desktop = URL(fileURLWithPath: "/Users/test/Desktop", isDirectory: true)
  static let shots = URL(fileURLWithPath: "/Users/test/Shots", isDirectory: true)

  struct Row: Sendable, CustomTestStringConvertible {
    var name: String
    /// Events before the last one. `probed` events answer the probe in
    /// flight (the gate's current token).
    var before: [Step]
    var last: Step
    var actions: [Expected]
    var access: ScreenshotFolderAccess
    var folder: URL?
    var testDescription: String { name }
  }

  /// An event, with `answer` standing for "the probe in flight answers".
  enum Step: Sendable {
    case event(Gate.Event)
    case answer(FolderReadResult)
    /// An answer to a probe that is no longer the one in flight.
    case staleAnswer(FolderReadResult)
    /// Time passes (the monotonic clock the gate is given).
    case wait(Duration)
  }

  /// An action without its token.
  enum Expected: Equatable, Sendable {
    case probe(URL)
    case watch(URL)
    case stopWatch
  }

  static let d = desktop
  /// The guard against a prompt loop: while denied, "settings again" reads
  /// at most this often (lead, review round 1).
  static let retry = ScreenshotAccessGate.deniedRetryInterval
  static let rows: [Row] = [
    // Off.
    Row(
      name: "starts not needed", before: [], last: .event(.turnedOff), actions: [],
      access: .notNeeded, folder: nil),
    // The first settings with history on: read the folder at once, so the
    // macOS prompt comes at start (Q10).
    Row(
      name: "on asks at once", before: [], last: .event(.turnedOn(d)), actions: [.probe(d)],
      access: .notAsked, folder: d),
    Row(
      name: "readable: granted, watch", before: [.event(.turnedOn(d))], last: .answer(.readable),
      actions: [.watch(d)], access: .granted, folder: d),
    Row(
      name: "denied: no watch", before: [.event(.turnedOn(d))], last: .answer(.denied),
      actions: [.stopWatch], access: .denied, folder: d),
    Row(
      name: "other failure: not asked, no watch", before: [.event(.turnedOn(d))],
      last: .answer(.failed), actions: [], access: .notAsked, folder: d),
    // While a probe waits (the prompt is open), no second probe.
    Row(
      name: "settings again while asking: nothing", before: [.event(.turnedOn(d))],
      last: .event(.settingsAgain(d)), actions: [], access: .notAsked, folder: d),
    Row(
      name: "folder check while asking: nothing", before: [.event(.turnedOn(d))],
      last: .event(.folderCheck(d)), actions: [], access: .notAsked, folder: d),
    // Denied: no read on a timer (no nagging).
    Row(
      name: "denied: folder check waits", before: [.event(.turnedOn(d)), .answer(.denied)],
      last: .event(.folderCheck(d)), actions: [], access: .denied, folder: d),
    // Denied: the host sending settings again asks again (silent after a
    // denial: macOS keeps the answer).
    Row(
      name: "denied: settings again after 10 minutes asks again",
      before: [.event(.turnedOn(d)), .answer(.denied), .wait(retry)],
      last: .event(.settingsAgain(d)), actions: [.probe(d)], access: .denied, folder: d),
    // Prompt-loop guard: if macOS did not keep the "Don't Allow", each
    // settings.set from the host would show the prompt again.
    Row(
      name: "denied: settings again at once: nothing",
      before: [.event(.turnedOn(d)), .answer(.denied)], last: .event(.settingsAgain(d)),
      actions: [], access: .denied, folder: d),
    Row(
      name: "denied: settings again 1 s later: nothing",
      before: [.event(.turnedOn(d)), .answer(.denied), .wait(.seconds(1))],
      last: .event(.settingsAgain(d)), actions: [], access: .denied, folder: d),
    Row(
      name: "denied: settings again just under 10 minutes: nothing",
      before: [.event(.turnedOn(d)), .answer(.denied), .wait(retry - .seconds(1))],
      last: .event(.settingsAgain(d)), actions: [], access: .denied, folder: d),
    Row(
      name: "denied again: the 10 minutes start again",
      before: [
        .event(.turnedOn(d)), .answer(.denied), .wait(retry), .event(.settingsAgain(d)),
        .answer(.denied), .wait(.seconds(1)),
      ],
      last: .event(.settingsAgain(d)), actions: [], access: .denied, folder: d),
    Row(
      name: "denied: the minute check after 10 minutes still waits",
      before: [.event(.turnedOn(d)), .answer(.denied), .wait(retry)],
      last: .event(.folderCheck(d)), actions: [], access: .denied, folder: d),
    Row(
      name: "denied: off and on asks again",
      before: [.event(.turnedOn(d)), .answer(.denied), .event(.turnedOff)],
      last: .event(.turnedOn(d)), actions: [.probe(d)], access: .notAsked, folder: d),
    // A later grant clears the denied state.
    Row(
      name: "denied then readable: granted",
      before: [
        .event(.turnedOn(d)), .answer(.denied), .wait(retry), .event(.settingsAgain(d)),
      ],
      last: .answer(.readable), actions: [.watch(d)], access: .granted, folder: d),
    Row(
      name: "denied then granted after off and on at once",
      before: [
        .event(.turnedOn(d)), .answer(.denied), .event(.turnedOff), .event(.turnedOn(d)),
      ],
      last: .answer(.readable), actions: [.watch(d)], access: .granted, folder: d),
    // Granted: nothing more to ask.
    Row(
      name: "granted: settings again nothing",
      before: [.event(.turnedOn(d)), .answer(.readable)], last: .event(.settingsAgain(d)),
      actions: [], access: .granted, folder: d),
    Row(
      name: "granted: folder check keeps the watch",
      before: [.event(.turnedOn(d)), .answer(.readable)], last: .event(.folderCheck(d)),
      actions: [.watch(d)], access: .granted, folder: d),
    // A failure that is not a denial is tried again at the next check.
    Row(
      name: "failed: folder check asks again",
      before: [.event(.turnedOn(d)), .answer(.failed)], last: .event(.folderCheck(d)),
      actions: [.probe(d)], access: .notAsked, folder: d),
    // The folder moved: a new folder needs its own answer.
    Row(
      name: "moved while granted: stop, ask for the new folder",
      before: [.event(.turnedOn(d)), .answer(.readable)], last: .event(.folderCheck(shots)),
      actions: [.stopWatch, .probe(shots)], access: .notAsked, folder: shots),
    Row(
      name: "moved while denied: ask for the new folder",
      before: [.event(.turnedOn(d)), .answer(.denied)], last: .event(.folderCheck(shots)),
      actions: [.stopWatch, .probe(shots)], access: .notAsked, folder: shots),
    Row(
      name: "moved by settings again: ask for the new folder",
      before: [.event(.turnedOn(d)), .answer(.readable)], last: .event(.settingsAgain(shots)),
      actions: [.stopWatch, .probe(shots)], access: .notAsked, folder: shots),
    // A screenshot that cannot be read while granted: access may be gone.
    Row(
      name: "read failed while granted: ask again",
      before: [.event(.turnedOn(d)), .answer(.readable)], last: .event(.readFailed),
      actions: [.probe(d)], access: .granted, folder: d),
    Row(
      name: "revoked: denied, stop",
      before: [.event(.turnedOn(d)), .answer(.readable), .event(.readFailed)],
      last: .answer(.denied), actions: [.stopWatch], access: .denied, folder: d),
    Row(
      name: "recheck failed for another reason: stays granted",
      before: [.event(.turnedOn(d)), .answer(.readable), .event(.readFailed)],
      last: .answer(.failed), actions: [], access: .granted, folder: d),
    Row(
      name: "read failed while denied: nothing",
      before: [.event(.turnedOn(d)), .answer(.denied)], last: .event(.readFailed),
      actions: [], access: .denied, folder: d),
    Row(
      name: "read failed while a recheck waits: nothing",
      before: [.event(.turnedOn(d)), .answer(.readable), .event(.readFailed)],
      last: .event(.readFailed), actions: [], access: .granted, folder: d),
    // Off: stop, forget, and drop any answer still to come.
    Row(
      name: "off while granted: stop", before: [.event(.turnedOn(d)), .answer(.readable)],
      last: .event(.turnedOff), actions: [.stopWatch], access: .notNeeded, folder: nil),
    Row(
      name: "answer after off: dropped",
      before: [.event(.turnedOn(d)), .event(.turnedOff)], last: .staleAnswer(.readable),
      actions: [], access: .notNeeded, folder: nil),
    Row(
      name: "old folder's answer after a move: dropped",
      before: [.event(.turnedOn(d)), .event(.folderCheck(shots))], last: .staleAnswer(.denied),
      actions: [], access: .notAsked, folder: shots),
    Row(
      name: "on again while on: same as settings again",
      before: [.event(.turnedOn(d)), .answer(.denied), .wait(retry)],
      last: .event(.turnedOn(d)), actions: [.probe(d)], access: .denied, folder: d),
    Row(
      name: "on again while on and just denied: nothing",
      before: [.event(.turnedOn(d)), .answer(.denied)], last: .event(.turnedOn(d)),
      actions: [], access: .denied, folder: d),
    // A moved folder needs its own answer, at once, also just after a denial.
    Row(
      name: "denied: moved at once asks for the new folder",
      before: [.event(.turnedOn(d)), .answer(.denied), .wait(.seconds(1))],
      last: .event(.settingsAgain(shots)), actions: [.stopWatch, .probe(shots)],
      access: .notAsked, folder: shots),
  ]

  @Test(arguments: rows)
  func decides(_ row: Row) {
    var gate = Gate()
    var staleToken = -1
    var now: Duration = .seconds(1000)
    func run(_ step: Step) -> [Gate.Action] {
      switch step {
      case .event(let event):
        if let token = gate.pendingToken { staleToken = token }
        return gate.handle(event, now: now)
      case .answer(let result):
        guard let token = gate.pendingToken else {
          Issue.record("no probe in flight")
          return []
        }
        return gate.handle(.probed(token: token, result), now: now)
      case .staleAnswer(let result):
        return gate.handle(.probed(token: staleToken, result), now: now)
      case .wait(let time):
        now += time
        return []
      }
    }
    for step in row.before { _ = run(step) }
    let actions = run(row.last).map { action -> Expected in
      switch action {
      case .probe(let url, _): .probe(url)
      case .watch(let url): .watch(url)
      case .stopWatch: .stopWatch
      }
    }

    #expect(actions == row.actions)
    #expect(gate.access == row.access)
    #expect(gate.folder == row.folder)
  }

  /// Each probe has its own token, so an answer is matched to its question.
  @Test func eachProbeHasANewToken() {
    var gate = Gate()
    let first = gate.handle(.turnedOn(Self.desktop), now: .zero)
    _ = gate.handle(.turnedOff, now: .zero)
    let second = gate.handle(.turnedOn(Self.desktop), now: .zero)
    #expect(first != second)
  }
}
