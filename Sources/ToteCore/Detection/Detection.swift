/// What a copy looks like to type detection: only the parts it needs, so
/// detection stays a pure function that does not depend on how capture (S3)
/// or the store (S2) model a copy.
///
/// The helper builds it from a captured copy: every pasteboard type of every
/// item in pasteboard order (first item first, each item's types in the order
/// the app declared them, most faithful first), and the copy's plain text
/// decoded from the first item that has some.
public struct DetectionInput: Sendable, Equatable {
  /// Pasteboard type ids (UTIs such as `public.png`), in pasteboard order.
  /// Order matters: an app lists its most faithful type first, so a rich
  /// text copy that also carries a picture of itself lists text first.
  public var types: [String]
  /// The copy's plain text, or `nil` when it has none.
  public var text: String?

  public init(types: [String], text: String?) {
    self.types = types
    self.text = text
  }
}

/// The kind detection picks for a copy. Raw values are the same as the
/// store's `ClipKind` and the wire's `ToteProtocol.ClipKind`, so the helper
/// maps between them by raw value.
public enum DetectedKind: String, Sendable, CaseIterable, Equatable {
  case text, link, image, file, color, code, json
}

/// A tag detection adds to a clip so search and filters can find it
/// (DESIGN.md section 2: error, stack trace, terminal output, JSON, URL,
/// colour, code).
public enum AutoTag: String, Sendable, CaseIterable, Equatable {
  case error
  case stackTrace = "stack-trace"
  case terminalOutput = "terminal-output"
  case json
  case url
  case color
  case code
}

/// A colour read from text, in sRGB. Each part is between 0 and 1.
public struct DetectedColor: Sendable, Equatable {
  public var red: Double
  public var green: Double
  public var blue: Double
  public var alpha: Double

  public init(red: Double, green: Double, blue: Double, alpha: Double = 1) {
    self.red = red
    self.green = green
    self.blue = blue
    self.alpha = alpha
  }
}

/// What detection found for one copy.
public struct Detection: Sendable, Equatable {
  public var kind: DetectedKind
  public var tags: Set<AutoTag>
  /// The parsed colour when `kind` is `.color`, so the card and the preview
  /// can draw it without parsing the text again.
  public var color: DetectedColor?

  public init(kind: DetectedKind, tags: Set<AutoTag> = [], color: DetectedColor? = nil) {
    self.kind = kind
    self.tags = tags
    self.color = color
  }
}
