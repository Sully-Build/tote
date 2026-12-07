import Testing

/// Runs `body` once and records a test issue when it takes longer than
/// `budget`. Use it for worst-case-input tests (AGENTS.md, Testing rules):
/// code that scans clip content or the store, fed the largest allowed input
/// and adversarial shapes such as one long line or no separators.
///
/// The failure it prevents: work that grows faster than its input (a
/// per-clip check on every row, a regex that backtracks) passes on small
/// fixtures and then takes seconds on a real history. Such code is slower by
/// orders of magnitude, so pick a budget about 10 times the time you measure
/// locally in a debug build. That leaves room for a slow CI runner, and a
/// quadratic or backtracking version still fails.
///
/// It uses `ContinuousClock`, which is monotonic, so a wall-clock change
/// during the run cannot make a slow body look fast. It cannot stop a body
/// that never returns; the per-step limit in `scripts/check.sh` does that.
/// The issue text holds only the two durations, never the input (rule 7).
@discardableResult
func expectWithinBudget<T>(
  _ budget: Duration,
  sourceLocation: SourceLocation = #_sourceLocation,
  _ body: () throws -> T
) rethrows -> T {
  let clock = ContinuousClock()
  let start = clock.now
  let result = try body()
  let elapsed = clock.now - start
  if elapsed > budget {
    Issue.record(
      "took \(elapsed), over the budget of \(budget)",
      sourceLocation: sourceLocation
    )
  }
  return result
}

/// `expectWithinBudget` for an async body, such as a call through the
/// shelf's async `ShelfSource`.
@discardableResult
func expectWithinBudget<T>(
  _ budget: Duration,
  isolation: isolated (any Actor)? = #isolation,
  sourceLocation: SourceLocation = #_sourceLocation,
  _ body: () async throws -> T
) async rethrows -> T {
  let clock = ContinuousClock()
  let start = clock.now
  let result = try await body()
  let elapsed = clock.now - start
  if elapsed > budget {
    Issue.record(
      "took \(elapsed), over the budget of \(budget)",
      sourceLocation: sourceLocation
    )
  }
  return result
}
