import Foundation
import GRDB
import Testing

@testable import ToteCore

/// Worst-case inputs for the pipeline (AGENTS.md, Testing rules). Every copy
/// goes through the pattern checks, detection, the hash and the store, and
/// each insert or sweep is followed by a count of the whole history. The
/// failure these catch: a step that grows faster than its input (a second
/// decode per check, a per-row scan in the count) is fine on test fixtures
/// and stalls the worker for seconds on a real copy or history.
///
/// Copy size: the host may set no size limit, so there is no largest copy.
/// 10 MB is the size S4 and S5 measured; every step here is linear, so
/// bigger copies cost proportionally more. Measured locally in a debug build:
/// see each test. Budgets are about 10 times the time in a full `swift test`
/// run, where tests run in parallel and are slower than alone.
@Suite struct CapturePipelineSpeedTests {
  static let tenMB = 10 * 1_000_000

  static func copy(_ text: String) -> CapturedCopy {
    CapturedCopy(
      changeCount: 1, capturedAt: Date(timeIntervalSince1970: 1_800_000_000),
      sourceApp: SourceApp(bundleID: "com.example.editor"),
      items: [
        .init(representations: [.init(type: .plainText, data: Data(text.utf8))])
      ])
  }

  struct Input: CustomTestStringConvertible, Sendable {
    let label: String
    let text: String
    var testDescription: String { label }
  }

  /// One long line with no separators; many short lines; prose; digits
  /// with card-like separators (the pattern checks look at these); `.env`
  /// shaped lines; a key header every line.
  static let inputs: [Input] = [
    Input(label: "one line, no separators", text: String(repeating: "a", count: tenMB)),
    Input(label: "short lines", text: String(repeating: "ab\n", count: tenMB / 3)),
    Input(
      label: "prose", text: String(repeating: "the quick brown fox jumps. ", count: tenMB / 27)),
    Input(label: "digits and dashes", text: String(repeating: "4111-1111 ", count: tenMB / 10)),
    Input(label: ".env lines", text: String(repeating: "NAME=value\n", count: tenMB / 11)),
    Input(
      label: "stack frames",
      text: String(repeating: "    at f (a.js:1:2)\n", count: tenMB / 20)),
  ]

  /// Measured locally, one test at a time: 0.6 to 2.1 s per input (debug,
  /// in-memory store). Almost all of it is S4's pattern checks, which grow
  /// linearly (about 0.19 s per MB of short lines; 2.5, 5, 10 and 20 MB
  /// measured). This is why the pipeline runs on a worker, not the main
  /// thread. In a full `swift test` run on a loaded machine: up to 6.5 s.
  @Test(arguments: inputs)
  func aTenMegabyteCopyGoesThroughThePipelineInTime(input: Input) throws {
    let store = try StoreFixtures.inMemoryStore()
    let copy = Self.copy(input.text)

    let outcome = expectWithinBudget(.seconds(60)) {
      CapturePipeline.process(copy, rules: CaptureRules(), store: store)
    }

    guard case .stored = outcome.event else {
      Issue.record("not stored: \(outcome.event)")
      return
    }
    #expect(outcome.count == 1)
  }

  /// A full history: 50,000 clips (far past 30 days of copying; "forever"
  /// retention can get there). A new copy is stored and counted, and a sweep
  /// that deletes half of them runs, both within the budget. Measured
  /// locally with 100,000 clips: about 2 ms for the copy and count, about
  /// 0.33 s for the sweep.
  @Test func aFullHistoryStaysFastToStoreCountAndSweep() throws {
    let clock = ManualClock()
    let store = try StoreFixtures.inMemoryStore(clock: clock)
    try Self.fill(store, clips: 50_000, now: clock.now)
    clock.advance(days: 1)

    let outcome = expectWithinBudget(.milliseconds(500)) {
      CapturePipeline.process(Self.copy("one more"), rules: CaptureRules(), store: store)
    }
    #expect(outcome.count == 50_001)

    let deleted = try expectWithinBudget(.seconds(5)) {
      try store.sweep(retention: .days30)
    }
    #expect(deleted == 25_000)
  }

  /// Bulk rows straight into the tables, so the setup takes a second, not a
  /// minute. Half are 40 days old (swept at 30 days), half are fresh.
  static func fill(_ store: ClipStore, clips: Int, now: Date) throws {
    try store.database.write { db in
      for index in 0..<clips {
        let copiedAt = now.timeIntervalSince1970 - (index.isMultiple(of: 2) ? 40 * 86_400 : 0)
        try db.execute(
          sql: "INSERT INTO clips (content_hash, kind, text, copied_at) VALUES (?, 'text', ?, ?)",
          arguments: ["hash-\(index)", "clip number \(index)", copiedAt])
        let id = db.lastInsertedRowID
        try db.execute(
          sql: """
            INSERT INTO clip_types (clip_id, item, position, type, byte_count, data)
            VALUES (?, 0, 0, 'public.utf8-plain-text', 4, x'61626364')
            """,
          arguments: [id])
        try db.execute(
          sql: "INSERT INTO clip_tags (clip_id, tag) VALUES (?, 'code')", arguments: [id])
      }
    }
  }
}
