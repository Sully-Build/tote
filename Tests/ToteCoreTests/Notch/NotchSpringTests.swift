import Testing

@testable import ToteCore

/// Values from DESIGN.md section 3 ("Animation" row).
@Suite struct NotchSpringTests {
  static let cases: [(NotchPhase, NotchSpring)] = [
    (.open, NotchSpring(response: 0.42, dampingFraction: 0.8, interactive: false)),
    (.closed, NotchSpring(response: 0.45, dampingFraction: 1.0, interactive: false)),
    // Hover growth is a resize: the interactive spring.
    (.peek, NotchSpring(response: 0.38, dampingFraction: 0.8, interactive: true)),
  ]

  @Test(arguments: cases)
  func eachPhaseIsReachedWithTheDesignSpring(phase: NotchPhase, spring: NotchSpring) {
    #expect(NotchSpring.toward(phase) == spring)
  }
}
