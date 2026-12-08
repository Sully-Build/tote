import Foundation
import Testing

@testable import ToteCore

/// The production timer of the file picture time limit (B3), which every
/// other file picture test replaces with `ManualTimer`. Swift 6.2.3 debug
/// builds aborted the test process in `swift_task_dealloc` ("freed pointer
/// was not the last allocation") when a `Task.sleep` wrapped in a closure
/// value was cancelled inside the race (R8 development, 2026-12-07 13:11;
/// W2 saw the same in `OCRWorker`). These tests run the real timer through
/// all three ways a race ends, a few rounds each; `TimerShapeTests` keeps
/// the shape out. No result here depends on the machine's speed: a limit
/// of an hour cannot run out first, and a fake that never answers can only
/// time out. Rounds are few because each one hops to the main actor, which
/// a full parallel run under load keeps busy (200 rounds passed the hang
/// limit at a load average of 130). A round that fails ends the test, so a
/// cancel by the hang limit gives one issue, not one per round.
@MainActor @Suite(.timeLimit(.minutes(1))) struct FilePicturesRealTimerTests {
  typealias F = FilePictureFixtures

  static let rounds = 20
  let maker = FakeFilePictureMaker()

  /// The picture wins; the real timer is cancelled mid-sleep.
  @Test func theRealTimerIsCancelledWhenThePictureWins() async {
    maker.set(F.report, F.stamp(), picture: F.photo)
    let pictures = FilePictures(maker: maker, timeLimit: .seconds(3600))
    for round in 1...Self.rounds {
      let outcome = await pictures.load(F.report, size: .preview, clipID: 1)
      #expect(outcome == .picture(F.photo))
      #expect(maker.pictureCalls.count == round)
      if outcome != .picture(F.photo) { return }
    }
  }

  /// The real timer runs out; the read that never answers is cancelled.
  @Test func theRealTimerEndsAReadThatNeverAnswers() async {
    maker.holdLookups(.untilCancelled)
    let pictures = FilePictures(maker: maker, timeLimit: .milliseconds(1))
    for round in 1...Self.rounds {
      let outcome = await pictures.load(F.report, size: .card, clipID: 1)
      #expect(outcome == .timedOut)
      if outcome != .timedOut { return }
      await maker.cancelled.wait(until: round)
      #expect(maker.cancels == round)
    }
  }

  /// The caller is cancelled while the real timer sleeps: both sides stop.
  @Test func cancellingTheCallerStopsTheRealTimer() async {
    maker.holdLookups(.untilCancelled)
    let pictures = FilePictures(maker: maker, timeLimit: .seconds(3600))
    for round in 1...Self.rounds {
      let task = Task { await pictures.load(F.report, size: .card, clipID: 1) }
      await maker.held.wait(until: round)
      task.cancel()
      await maker.cancelled.wait(until: round)
      let outcome = await task.value
      #expect(outcome == nil)
      if outcome != nil { return }
    }
  }
}

/// Where shipped code may sleep (B3). Swift 6.2.3 aborted the debug test
/// process when a closure value that wraps `Task.sleep` (a stored closure,
/// a `static let`, an initializer's default, or a closure passed as an
/// argument) was called from a task and cancelled while it slept (R8 on
/// 2026-12-07 13:11, W2 before it). Whether it crashes depends on code
/// generation (the same closure ran clean in a later tree), so passing
/// runs cannot prove a sleep safe, and a pattern check is easy to fool
/// (review round 1: a closure argument, a sleep inside `do {}`). So every
/// sleep line in ToteCore, ToteUI and ToteHelper is listed here, exactly
/// as written. A new, changed or moved sleep fails until a reviewer has
/// checked that it is called directly in a function or `Task {}` body,
/// never inside a closure value, and has added its line with the reason.
enum SleepAllowList {
  /// Path under `Sources/` -> each sleep line, with its indentation.
  static let reviewed: [String: [String]] = [
    // A `Task { @MainActor in }` body: the task's own code, no closure value.
    "ToteCore/Notch/NotchScheduler.swift": ["      try? await Task.sleep(for: delay)"],
    // W2 shape: `nil` seam, called directly in the `addTask` body.
    "ToteCore/Tools/ShelfTools.swift": ["          try await Task.sleep(for: limit)"],
    // R14c pause in an actor method; W2 time limit in the `addTask` body.
    "ToteCore/OCR/OCRWorker.swift": [
      "      try await Task.sleep(for: pacing.gap)",
      "          try await Task.sleep(for: limit)",
    ],
    // B3: `nil` seam, called directly in `TimeLimit.run`'s timer task.
    "ToteCore/FilePictures/FilePictures.swift": [
      "            ranOut = (try? await Task.sleep(for: limit)) != nil"
    ],
  ]

  /// The sleep lines of one file: any `.sleep(` call (`Task.sleep`,
  /// `Thread.sleep`, a clock's `sleep`), comments left out.
  static func sleepLines(in text: String) -> [String] {
    text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init).filter {
      line in
      let code = line.trimmingCharacters(in: .whitespaces)
      return !code.hasPrefix("//") && code.contains(".sleep(")
    }
  }

  /// What differs from `allowed`, one message per file. Empty: every sleep
  /// is a reviewed one and every reviewed one is still there.
  static func problems(files: [String: String], allowed: [String: [String]] = reviewed)
    -> [String]
  {
    var problems: [String] = []
    for path in Set(files.keys).union(allowed.keys).sorted() {
      let found = files[path].map(sleepLines(in:)) ?? []
      let expected = allowed[path] ?? []
      if found.sorted() != expected.sorted() {
        problems.append(
          "\(path): sleep lines \(found) differ from the reviewed \(expected). Call "
            + "Task.sleep directly in a function or Task {} body, never in a closure value; "
            + "after review, update SleepAllowList.reviewed with the reason.")
      }
    }
    return problems
  }
}

@Suite struct TimerShapeTests {
  /// Every shipped Swift file, keyed by its path under `Sources/`.
  static func shippedSources() throws -> [String: String] {
    let sources = URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
      .deletingLastPathComponent().appendingPathComponent("Sources")
    var files: [String: String] = [:]
    for target in ["ToteCore", "ToteUI", "ToteHelper"] {
      let folder = sources.appendingPathComponent(target)
      let walker = try #require(
        FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil))
      for case let file as URL in walker where file.pathExtension == "swift" {
        let path = String(file.standardizedFileURL.path.dropFirst(sources.path.count + 1))
        files[path] = try String(contentsOf: file, encoding: .utf8)
      }
    }
    return files
  }

  @Test func shippedCodeSleepsOnlyWhereReviewed() throws {
    let files = try Self.shippedSources()
    #expect(files.count > 50)
    #expect(SleepAllowList.problems(files: files) == [])
  }

  struct Sample: CustomTestStringConvertible, Sendable {
    let name: String
    let path: String
    let text: String
    let caught: Bool
    var testDescription: String { name }
  }

  /// The checker itself, fed sample source text. T1 and T2 are the review
  /// round 1 mutations that the old regex check let through.
  @Test(arguments: [
    Sample(
      name: "T1 closure argument wraps the sleep", path: "ToteUI/ShelfResources.swift",
      text: """
            let filePictures = FilePictures(
              maker: QuickLookFilePictures(), cache: cache,
              sleep: { try await Task.sleep(for: $0) })
        """, caught: true),
    Sample(
      name: "T2 sleep inside do in a static let closure",
      path: "ToteCore/FilePictures/FilePictures.swift",
      text: """
          nonisolated public static let sleep: @Sendable (Duration) async throws -> Void = { limit in
            do { try await Task.sleep(for: limit) }
          }
                    ranOut = (try? await Task.sleep(for: limit)) != nil
        """, caught: true),
    Sample(
      name: "T3 the direct sleep moved into a closure (same count)",
      path: "ToteCore/FilePictures/FilePictures.swift",
      text: """
          static let sleep: @Sendable (Duration) async throws -> Void = { limit in
            try await Task.sleep(for: limit)
          }
        """, caught: true),
    Sample(
      name: "T4 a reviewed sleep removed", path: "ToteCore/Notch/NotchScheduler.swift",
      text: "      handle.task = Task { @MainActor in }", caught: true),
    Sample(
      name: "control: the reviewed line as written",
      path: "ToteCore/Notch/NotchScheduler.swift",
      text: """
            handle.task = Task { @MainActor in
              try? await Task.sleep(for: delay)
              // a comment about Task.sleep(for:) is not a sleep
        """, caught: false),
  ])
  func theCheckerCatchesEveryUnreviewedSleep(sample: Sample) {
    // Only the sample's file is compared, against its own reviewed lines.
    let allowed = SleepAllowList.reviewed.filter { $0.key == sample.path }
    let problems = SleepAllowList.problems(files: [sample.path: sample.text], allowed: allowed)
    #expect(problems.isEmpty == !sample.caught, "\(problems)")
  }
}
