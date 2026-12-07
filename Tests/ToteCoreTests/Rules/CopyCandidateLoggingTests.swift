import Testing

@testable import ToteCore

/// AGENTS.md rule 7: printing a candidate (in a log, a crash report or a
/// failed test) must not print the copied text.
@Suite struct CopyCandidateLoggingTests {
  @Test func descriptionHoldsNoText() {
    let candidate = CopyCandidate(
      types: ["public.utf8-plain-text"], sourceAppBundleID: "com.example.Notes", byteCount: 9,
      texts: ["hunter22-secret"])
    for printed in [String(describing: candidate), String(reflecting: candidate), "\(candidate)"] {
      #expect(!printed.contains("hunter22"))
      #expect(printed.contains("public.utf8-plain-text"))
      #expect(printed.contains("1 text"))
    }
    // `dump` walks a Mirror, not `description`.
    var dumped = ""
    dump(candidate, to: &dumped)
    #expect(!dumped.contains("hunter22"))
    #expect(dumped.contains("public.utf8-plain-text"))
    #expect(dumped.contains("textCount"))
  }
}
