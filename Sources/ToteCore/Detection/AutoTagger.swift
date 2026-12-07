import Foundation

extension ContentDetector {
  /// Error, stack trace and terminal output tags for plain text. Each test
  /// needs a shape that prose does not have (a frame line, a prompt, an
  /// `XxxError:` at the start of a line), so a sentence that only mentions
  /// an error gets no tag.
  /// `sample` is the start of the copy (`scanCharacterLimit`).
  static func contentTags(_ sample: String) -> Set<AutoTag> {
    let sample = sample.replacingOccurrences(of: "\r\n", with: "\n")
    let lines = sample.split(separator: "\n")
    // Frames, prompts and command output are short lines. Leaving out very
    // long lines keeps those patterns cheap on a copy that is one huge line
    // (minified code, a list of emails), and no real frame or prompt is lost.
    let shortLines = lines.filter { $0.utf8.count <= shapeLineLimit }.joined(separator: "\n")
    var tags: Set<AutoTag> = []
    if TagPatterns.error.matches(sample) { tags.insert(.error) }
    if isStackTrace(shortLines) { tags.insert(.stackTrace) }
    let nonBlankLines = lines.count { $0.contains { !$0.isWhitespace } }
    if isTerminalOutput(shortLines, nonBlankLines: nonBlankLines) { tags.insert(.terminalOutput) }
    return tags
  }

  /// Lines longer than this (in UTF-8 bytes) are not checked for frame,
  /// prompt or command-output shapes.
  static let shapeLineLimit = 4096

  /// Two frames, or one frame under a trace header. One frame-like line on
  /// its own is too weak: a sentence can look like one.
  static func isStackTrace(_ sample: String) -> Bool {
    let frames = TagPatterns.frame.count(sample)
    return frames >= 2 || (frames >= 1 && TagPatterns.traceHeader.matches(sample))
  }

  /// A prompt line with output after it, two lines of known command output,
  /// or a shell's own error line. A lone `$ npm install` is a command from
  /// docs, not terminal output.
  static func isTerminalOutput(_ sample: String, nonBlankLines: Int) -> Bool {
    if TagPatterns.shellError.matches(sample) { return true }
    if TagPatterns.commandOutput.count(sample) >= 2 { return true }
    return nonBlankLines >= 2 && TagPatterns.prompt.matches(sample)
  }
}

/// A multi-line pattern. `^` and `$` match at each line. Patterns use
/// `[ \t]` rather than `\s` for spaces inside a line, so a match never runs
/// across lines.
struct LinePattern: Sendable {
  let regex: NSRegularExpression

  init(_ alternatives: [String]) {
    // The patterns are fixed in source, so a bad one is a bug that every
    // test run hits at once.
    regex = try! NSRegularExpression(
      pattern: alternatives.map { "(?:\($0))" }.joined(separator: "|"),
      options: [.anchorsMatchLines])
  }

  func matches(_ text: String) -> Bool {
    regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
  }

  func count(_ text: String) -> Int {
    regex.numberOfMatches(in: text, range: NSRange(text.startIndex..., in: text))
  }
}

enum TagPatterns {
  /// Every group, for the worst-case speed tests.
  static let all = [error, frame, traceHeader, prompt, commandOutput, shellError]

  static let error = LinePattern([
    // TypeError: …, Error [ERR_X]: …, java.lang.NullPointerException: …,
    // Uncaught TypeError: …, Unhandled exception. System.XxxException: …
    #"^[ \t]*(?:Uncaught |Unhandled exception\. )?(?:[A-Za-z_$][\w$]*\.)*[A-Za-z_$]*(?:Error|Exception)(?:[ \t]*\[[^\]\n]+\])?: "#,
    #"^Exception in thread "#,
    #"^Traceback \(most recent call last\):"#,
    // Go panic, git fatal, cargo/swift `error:`, rustc `error[E0425]:`.
    #"^(?:panic|fatal|error|ERROR|FATAL)(?:\[\w+\])?: "#,
    #"\bFatal error: "#,
    #":\d+(?::\d+)?: (?:fatal )?error: "#,
    #"\berror TS\d+: "#,
    #"\bpanicked at "#,
    #"^npm (?:ERR!|error) "#,
    #"^error Command failed"#,
    #"^make(?:\[\d+\])?: \*\*\* "#,
    // Log levels only in log-line shapes, so "Priority: CRITICAL" in a
    // ticket is not an error: `[ERROR]`, `ERROR:` at the start, the level
    // right after a timestamp, or between pipes. The first token must hold
    // a real date (2026-12-07) or time (10:00, 10:00:01), so "3 ERROR codes
    // were found" is prose (S5 review round 2). The atomic group keeps the
    // first date or time it finds and the possessive `\S*+` the rest of the
    // token, so a long token is scanned once: the match stays linear.
    #"\[(?:ERROR|FATAL|CRITICAL)\]"#,
    #"^(?:ERROR|FATAL|CRITICAL):"#,
    #"^(?>\S*?(?:\d{4}-\d{2}-\d{2}|\d{1,2}:\d{2}))\S*+(?:[ \t]+[^\s\d]*\d\S*+)?[ \t]+(?:ERROR|FATAL|CRITICAL)\b"#,
    #"\|[ \t]*(?:ERROR|FATAL|CRITICAL)[ \t]*\|"#,
    #"\blevel=(?:error|fatal|crit|critical)\b"#,
    #": (?:command not found|No such file or directory|Permission denied)"#,
    #"\bSegmentation fault\b"#,
    // Ruby: `… (ZeroDivisionError)` at the end of the first line.
    #"\((?:\w+::)*\w*(?:Error|Exception)\)$"#,
    #"\bThread \d+ Crashed\b|\bProgram crashed\b"#,
  ])

  static let frame = LinePattern([
    // V8 (Node, Chrome) and Rust: `at fn (path:line:col)` / `at path:line:col`.
    // The location needs a `/`, `.` or `\` so `at 10:30:45` is not a frame.
    // That need is a lookahead: two stars over the same characters around a
    // separator backtrack in O(n^2) and took 16 s on one 64 KB line.
    #"^[ \t]+at (?:[^\n]+ \()?(?=[^\s()]*[/.\\])[^\s()]*:\d+:\d+\)?[ \t]*$"#,
    // Java, Kotlin, C#: `at pkg.Class.method(File.java:12)`.
    #"^[ \t]+at [^\s(]+\([^)\n]*\)(?: in [^\n]+:line \d+)?[ \t]*$"#,
    // Firefox and Safari: `fn@url:line:col`.
    #"^[^\s@]*@(?=\S*[/.])\S*:\d+:\d+$"#,
    // Python.
    #"^[ \t]+File "[^"\n]+", line \d+"#,
    // Go: a tab, then `path.go:line +0x1d`.
    #"^[ \t]+\S+\.go:\d+(?: \+0x[0-9a-f]+)?$"#,
    // Apple: crash reports, Swift runtime traces, the Swift backtracer.
    #"^[ \t]*\d+[ \t]+[^\n]*0x[0-9a-fA-F]{6,}[ \t]"#,
    // lldb `bt`.
    #"^[ \t]*\*?[ \t]*frame #\d+: 0x[0-9a-fA-F]+"#,
    // Ruby: `path.rb:12:in 'method'`.
    #"^[ \t]*(?:from )?\S+:\d+:in [`'][^\n]*'"#,
    // PHP.
    #"^#\d+ (?:\{main\}|\S[^\n]*\(\d+\): )"#,
  ])

  static let traceHeader = LinePattern([
    #"^Traceback \(most recent call last\):"#,
    #"^goroutine \d+ \["#,
    #"^stack backtrace:"#,
    #"^(?:Current )?[Ss]tack trace:"#,
    #"^Thread \d+ (?:Crashed|crashed)"#,
  ])

  static let prompt = LinePattern([
    // A bare `$` or `%` also starts prose ("$ Apples are cheap") and LaTeX
    // comments, so it needs a command-looking first word.
    #"^[$%] (?:sudo |cd |ls\b|git |npm |npx |node |deno |bun |yarn |pnpm |brew |swift |xcodebuild |python3? |pip3? |cargo |go |make\b|docker |kubectl |curl |cat |echo |open |\./|~/|/)"#,
    // bash `me@box:~/dir$ ls`, zsh `me@Mac dir % ls`, root `#`.
    #"^(?:\([\w.-]+\) )?[\w.-]+@[\w.-]+(?:[: ][^\n$#%]*)?[$#%] [A-Za-z./~]"#,
    #"^(?:\([\w.-]+\) )?➜ "#,
    #"^❯ \S"#,
    #"^PS [A-Z]:\\[^\n>]*> "#,
  ])

  static let commandOutput = LinePattern([
    #"^total \d+$"#,
    #"^[-dlcbps][rwxsStT-]{9}[@+.]?[ \t]+\d+ "#,
    #"^On branch \S+$"#,
    #"^Your branch is "#,
    #"^Changes (?:not staged for commit|to be committed):"#,
    #"^nothing to commit"#,
    #"^[ \t]+(?:modified|new file|deleted|renamed):[ \t]+\S"#,
    #"^(?:Enumerating|Counting|Compressing|Writing) objects: "#,
    #"^To \S+:\S+"#,
    #"^[ \t]+[0-9a-f]{7,}\.\.[0-9a-f]{7,} "#,
    #"^\[\S+ [0-9a-f]{7,}\] "#,
    #"^[ \t]*\d+ files? changed"#,
    #"^npm (?:ERR!|WARN|warn|error|notice) "#,
    #"^added \d+ packages?"#,
    #"^up to date, audited "#,
    #"^found \d+ vulnerabilit"#,
    #"^\[\d+/\d+\] "#,
    #"^make(?:\[\d+\])?: "#,
    #"^Build (?:complete|succeeded|failed)"#,
    #"^[ \t]*PID[ \t]+TTY"#,
    #"^(?:Requirement already satisfied|Successfully installed|Collecting) "#,
    #"^==> "#,
    #"^exit status \d+$"#,
  ])

  static let shellError = LinePattern([
    // A shell name alone starts ordinary lines ("fish: salmon"), so a shell's
    // own message must follow.
    #"^(?:zsh|bash|sh|fish): (?:\d+: )?[^\n]*(?:command not found|not found|No such file|Permission denied|parse error|syntax error|Unknown command)"#
  ])
}
