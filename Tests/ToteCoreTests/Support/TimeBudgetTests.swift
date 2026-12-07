import Foundation
import Testing

/// Proves `expectWithinBudget` can fail. A budget check that never fails
/// would let a quadratic search or a backtracking regex land green.
@Suite struct TimeBudgetTests {
  @Test func bodyUnderTheBudgetRecordsNoIssue() {
    expectWithinBudget(.seconds(5)) {}
  }

  @Test func returnsTheValueOfTheBody() {
    let value = expectWithinBudget(.seconds(5)) { 6 * 7 }
    #expect(value == 42)
  }

  @Test func bodyOverTheBudgetRecordsAnIssue() {
    withKnownIssue {
      expectWithinBudget(.milliseconds(1)) {
        Thread.sleep(forTimeInterval: 0.05)
      }
    } matching: { issue in
      issue.comments.contains { $0.rawValue.contains("over the budget") }
    }
  }

  @Test func errorFromTheBodyPassesThrough() {
    struct Boom: Error {}
    #expect(throws: Boom.self) {
      try expectWithinBudget(.seconds(5)) { throw Boom() }
    }
  }
}
