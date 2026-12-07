import Testing

@testable import ToteCore

@Suite struct ToteCoreScaffoldTests {
  /// Proves the test target links ToteCore and that Swift Testing runs in
  /// the gate. Replaced by real tests from S2 on.
  @Test func moduleReportsItsVersion() {
    #expect(Tote.version == "0.0.0")
  }
}
