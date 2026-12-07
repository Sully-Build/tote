import Foundation

/// What a shelf tool hands to the capture pipeline (S15): one copy with one
/// plain-text item, as if the user had copied the text. The pipeline then
/// runs the copy's rules (S4), type detection (S5) and the store (S2), so a
/// tool clip is kept, skipped, tagged and deduplicated exactly like a copy.
public enum ToolClip {
  /// The one type a tool clip has. Pasting it gives text everywhere.
  public static let textType = PasteboardType("public.utf8-plain-text")

  /// A picked colour as `#RRGGBB` (sRGB, upper case). Type detection reads
  /// that as a colour, and the card and preview paint it. The alpha is
  /// dropped: a screen pixel is opaque.
  public static func color(_ color: PickedColor, sourceApp: SourceApp?, at date: Date)
    -> CapturedCopy
  {
    let hex = ColorFormats(
      ShelfColor(red: color.red, green: color.green, blue: color.blue, alpha: 1)
    ).hex
    return copy(hex, sourceApp: sourceApp, at: date)
  }

  /// Recognised text with blank space cut from both ends; `nil` when no
  /// text is left (the area held none), so nothing is stored.
  public static func text(_ text: String, sourceApp: SourceApp?, at date: Date) -> CapturedCopy? {
    let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return nil }
    return copy(trimmed, sourceApp: sourceApp, at: date)
  }

  /// A tool clip is not a pasteboard change, so it has no change count: 0.
  /// The pipeline does not read it.
  private static func copy(_ text: String, sourceApp: SourceApp?, at date: Date) -> CapturedCopy {
    CapturedCopy(
      changeCount: 0, capturedAt: date, sourceApp: sourceApp,
      items: [CapturedCopy.Item(representations: [.init(type: textType, data: Data(text.utf8))])])
  }
}
