import Foundation

extension ContentDetector {
  /// Lines looked at to decide whether a copy is code.
  static let codeScanLineLimit = 200

  /// Code when at least half of the non-blank lines look like code. Each line
  /// test needs a shape that prose lacks (a keyword with code punctuation, a
  /// line ending in `{` or `;`, an assignment, a call, a tag). A line that
  /// ends like a sentence is never counted, so notes that mention `x = 5`
  /// stay text.
  static func isCode(_ text: String) -> Bool {
    let lines = text.split(whereSeparator: \.isNewline)
      .lazy
      .map { $0.trimmingCharacters(in: .whitespaces) }
      .filter { !$0.isEmpty }
      .prefix(codeScanLineLimit)
    var total = 0
    var code = 0
    for line in lines {
      total += 1
      if isCodeLine(line) { code += 1 }
    }
    return code > 0 && code * 2 >= total
  }

  static func isCodeLine(_ line: String) -> Bool {
    if CodePatterns.strongStart.matchesStart(line) { return true }
    if let last = line.last, ".?!。".contains(last) { return false }
    if line.hasSuffix("{") || line.hasSuffix(";") || line.hasSuffix("}") { return true }
    if line.hasPrefix("//") || line.hasPrefix("/*") || line.hasPrefix("*/")
      || line.hasPrefix("<!--") || line.hasPrefix("```")
    {
      return true
    }
    if CodePatterns.keywordStart.matchesStart(line),
      line.contains(where: { codePunctuation.contains($0) })
    {
      return true
    }
    for operatorToken in ["=>", "===", "!==", "&&", "||", "::", ":=", "->"]
    where line.contains(operatorToken) {
      return true
    }
    return CodePatterns.shapes.matchesStart(line)
  }

  static let codePunctuation: Set<Character> = [
    "(", ")", "{", "}", "[", "]", "=", ";", ":", "<", ">", "+", "*", "/", "%", "|", "\"", "$",
  ]
}

/// A pattern tested against one line, anchored at its start.
struct StartPattern: Sendable {
  let regex: NSRegularExpression

  init(_ alternatives: [String]) {
    // Fixed in source: a bad pattern is a bug every test run hits at once.
    regex = try! NSRegularExpression(
      pattern: "^(?:" + alternatives.map { "(?:\($0))" }.joined(separator: "|") + ")")
  }

  func matchesStart(_ line: String) -> Bool {
    regex.firstMatch(in: line, options: [.anchored], range: NSRange(line.startIndex..., in: line))
      != nil
  }
}

enum CodePatterns {
  /// Enough on its own, even when the line ends like a sentence.
  static let strongStart = StartPattern([
    #"#!/"#,
    #"#(?:include|import|define|pragma) "#,
    #"(?:import|package|using) [\w."<@/][^ ]*;?$"#,
    #"from \S+ import "#,
    #"SELECT .+ FROM "#,
    #"INSERT INTO "#,
    #"UPDATE \S+ SET "#,
    #"DELETE FROM "#,
    #"CREATE (?:TABLE|INDEX|VIEW|UNIQUE INDEX) "#,
  ])

  /// A keyword that starts a statement. Only counts with code punctuation
  /// on the line, so "let me know" and "for you" stay prose.
  static let keywordStart = StartPattern([
    #"(?:@\w+(?:\([^)]*\))? )*(?:(?:export|public|private|protected|internal|static|async|override|final|open|default) )*(?:func|function|def|class|struct|enum|interface|protocol|extension|impl|fn|let|const|var|val|return|if|else|elif|for|while|switch|case|guard|try|catch|except|finally|throw|defer|echo|module\.exports|exports\.)\b"#
  ])

  /// Assignment, a call, or an HTML tag.
  static let shapes = StartPattern([
    #"[A-Za-z_$][\w$.\[\]"']*[ \t]*(?:[-+*/%|&]|\?\?)?=[ \t]*[^=\s]"#,
    #"[A-Za-z_$][\w$.]*!?\(.*\)[;,]?$"#,
    #"</?[A-Za-z][\w-]*(?:\s[^>]*)?/?>"#,
  ])
}
