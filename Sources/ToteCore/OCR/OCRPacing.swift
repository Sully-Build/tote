import Foundation

/// How the OCR worker paces its reads (R14c).
///
/// Vision's memory after a read falls back only some time after the read
/// ends. Reads one right after another stack: 20 text-heavy screenshots in
/// a row peaked at 225 to 229 MB in a process doing nothing else (R14b),
/// near the 250 MB cap before the shelf's own memory. A pause between two
/// reads of one drain lets it fall back first. Never before the first read
/// and never after the last, so one image is read as fast as before.
public struct OCRPacing: Sendable, Equatable {
  /// The pause between two Vision reads of one drain. Zero: no pause.
  public var gap: Duration

  public init(gap: Duration) {
    self.gap = gap
  }

  /// No pause: tests and tools.
  public static let none = OCRPacing(gap: .zero)
  /// The helper's pacing.
  public static let betweenReads = OCRPacing(gap: .seconds(2))
}
