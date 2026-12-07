import Foundation
import Testing

@testable import ToteCore

/// The real Vision adapter on bundled fixture images. Vision reads the
/// image file or bytes only; it never looks at the screen, so this needs no
/// permission.
@Suite struct VisionTextRecognizerTests {
  static func fixture(_ name: String) throws -> URL {
    try #require(Bundle.module.url(forResource: "Fixtures/\(name)", withExtension: "png"))
  }

  @Test func readsTheTextOfAFixtureImageFromItsFile() async throws {
    let text = try await VisionTextRecognizer().recognizeText(
      in: .file(Self.fixture("ocr-two-lines")))

    #expect(text.contains("Invoice number 48213"))
    #expect(text.contains("Shipped to Lisbon"))
  }

  @Test func readsTheSameTextFromTheImageBytes() async throws {
    let data = try Data(contentsOf: Self.fixture("ocr-two-lines"))
    let text = try await VisionTextRecognizer().recognizeText(in: .data(data))

    #expect(text == "Invoice number 48213\nShipped to Lisbon")
  }

  @Test func anImageWithNoTextGivesEmptyText() async throws {
    let text = try await VisionTextRecognizer().recognizeText(
      in: .file(Self.fixture("ocr-blank")))

    #expect(text.isEmpty)
  }

  @Test func bytesThatAreNotAnImageThrow() async throws {
    await #expect(throws: (any Error).self) {
      try await VisionTextRecognizer().recognizeText(in: .data(Data("not an image".utf8)))
    }
  }

  @Test func aCancelledReadThrowsInsteadOfReturningText() async throws {
    let url = try Self.fixture("ocr-two-lines")
    let task = Task { try await VisionTextRecognizer().recognizeText(in: .file(url)) }
    task.cancel()

    await #expect(throws: CancellationError.self) { try await task.value }
  }
}
