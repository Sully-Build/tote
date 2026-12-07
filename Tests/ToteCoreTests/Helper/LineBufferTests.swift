import Foundation
import Testing

@testable import ToteCore

@Suite struct LineBufferTests {
  func bytes(_ text: String) -> Data { Data(text.utf8) }

  @Test func oneLinePerNewline() {
    var buffer = LineBuffer(maxLineBytes: 100)
    #expect(
      buffer.append(bytes("{\"a\":1}\n{\"b\":2}\n")) == [
        .line(bytes("{\"a\":1}")), .line(bytes("{\"b\":2}")),
      ])
  }

  @Test func aLineSplitAcrossChunksIsJoined() {
    var buffer = LineBuffer(maxLineBytes: 100)
    #expect(buffer.append(bytes("{\"a\"")) == [])
    #expect(buffer.append(bytes(":1}")) == [])
    #expect(buffer.append(bytes("\n{\"b")) == [.line(bytes("{\"a\":1}"))])
    #expect(buffer.append(bytes("\":2}\n")) == [.line(bytes("{\"b\":2}"))])
  }

  /// A multi-byte character split between two reads must not be decoded
  /// on its own: the buffer works on bytes and only cuts at "\n".
  @Test func aCharacterSplitAcrossChunksStaysWhole() {
    var buffer = LineBuffer(maxLineBytes: 100)
    let line = bytes("\"é😀\"")
    #expect(buffer.append(line.prefix(3)) == [])
    #expect(buffer.append(line.dropFirst(3) + bytes("\n")) == [.line(line)])
  }

  @Test func blankLinesAndCarriageReturnsAreIgnored() {
    var buffer = LineBuffer(maxLineBytes: 100)
    #expect(buffer.append(bytes("\n\r\n{}\r\n\n")) == [.line(bytes("{}"))])
  }

  /// A host bug or a hostile peer must not grow the helper's memory without
  /// end: a line over the limit is dropped, reported once, and the next
  /// line is read as normal.
  @Test func aLineOverTheLimitIsReportedOnceAndSkipped() {
    var buffer = LineBuffer(maxLineBytes: 8)
    #expect(buffer.append(bytes("123456")) == [])
    #expect(buffer.append(bytes("789")) == [.tooLong])
    #expect(buffer.append(bytes("0000000000000")) == [])
    #expect(buffer.append(bytes("00\n{}\n")) == [.line(bytes("{}"))])
  }

  @Test func exactlyTheLimitIsALine() {
    var buffer = LineBuffer(maxLineBytes: 8)
    #expect(buffer.append(bytes("12345678\n")) == [.line(bytes("12345678"))])
  }

  @Test func aLongLineInOneChunkIsTooLong() {
    var buffer = LineBuffer(maxLineBytes: 4)
    #expect(buffer.append(bytes("123456\n{}\n")) == [.tooLong, .line(bytes("{}"))])
  }

  @Test func finishReturnsTheLastLineWithoutANewline() {
    var buffer = LineBuffer(maxLineBytes: 100)
    #expect(buffer.append(bytes("{}\n{\"x\"")) == [.line(bytes("{}"))])
    #expect(buffer.finish() == [.line(bytes("{\"x\""))])
    #expect(buffer.finish() == [])
  }
}
