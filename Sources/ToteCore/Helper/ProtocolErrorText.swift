import Foundation

/// Turns a protocol decode error into text that is safe to log and to send
/// to the host in `event.error`.
///
/// AGENTS.md rule 7: clipboard content never goes to logs. Foundation's
/// `DecodingError` text (`debugDescription`, `String(describing:)`) can
/// repeat the bad value, for example an unknown enum raw value, and a bad
/// value can be clipboard text. So the text holds only the coding path and
/// the kind of failure, in the same `$.a.b[0]` form as the TS decoder's
/// `ProtocolDecodeError`, never the value or Foundation's own description.
public enum ProtocolErrorText {
  public static func describe(_ error: any Error) -> String {
    guard let error = error as? DecodingError else { return "$: invalid message" }
    switch error {
    case .typeMismatch(_, let context):
      return "\(path(context.codingPath)): wrong type"
    case .valueNotFound(_, let context):
      return "\(path(context.codingPath)): missing value"
    case .keyNotFound(let key, let context):
      return "\(path(context.codingPath + [key])): missing"
    case .dataCorrupted(let context):
      // An empty path with an underlying error is the JSON parser failing,
      // before any key was read.
      if context.codingPath.isEmpty, context.underlyingError != nil {
        return "$: not valid JSON"
      }
      return "\(path(context.codingPath)): invalid value"
    @unknown default:
      return "$: invalid message"
    }
  }

  /// The JSON path of a coding path: keys as `.key`, array positions as
  /// `[n]`. Keys are field names from the schema, never values.
  static func path(_ codingPath: [any CodingKey]) -> String {
    var text = "$"
    for key in codingPath {
      if let index = key.intValue {
        text += "[\(index)]"
      } else {
        text += ".\(key.stringValue)"
      }
    }
    return text
  }
}
