import Foundation

/// A kind of secret the pattern checks look for. The name is what gets
/// logged; the matched text never is (AGENTS.md rule 7).
public enum SensitivePattern: String, CaseIterable, Sendable {
  case cardNumber
  case privateKey
  case apiKey
  case envSecret
}

/// The pattern checks on copied text (BUILD_PLAN S4, DESIGN.md section 2:
/// "card numbers with a Luhn check, API keys, private keys, `.env`
/// content").
///
/// A false match drops a clip the user wanted, without a word; a miss
/// stores a secret. So each check is narrow: a known token prefix, a key
/// header, a card prefix plus Luhn, or a secret-named `.env` line with a
/// real-looking value. The table tests list the near-misses that must stay.
public enum SensitiveContent {
  /// The first pattern the text matches, checked in this order: private
  /// key, API key, `.env` secret, card number.
  public static func firstMatch(in text: String) -> SensitivePattern? {
    guard !text.isEmpty else { return nil }
    let range = NSRange(text.startIndex..., in: text)
    if privateKey.firstMatch(in: text, range: range) != nil { return .privateKey }
    if apiKey.firstMatch(in: text, range: range) != nil { return .apiKey }
    if hasEnvSecret(text, range: range) { return .envSecret }
    if hasCardNumber(text, range: range) { return .cardNumber }
    return nil
  }

  // MARK: Private keys

  /// PEM and OpenSSH private key headers (any algorithm word, encrypted or
  /// not, PGP key blocks) and PuTTY key files. The header alone is enough:
  /// a copy that holds it holds the key, or most of it.
  static let privateKey = regex(
    #"-----BEGIN (?:[A-Z0-9]+ )*PRIVATE KEY(?: BLOCK)?-----|PuTTY-User-Key-File-[0-9]+:"#)

  // MARK: API keys and tokens

  /// Token formats with a fixed prefix, so plain words and ids do not match.
  /// The shared start bound stops a prefix inside a longer word (`task-…`)
  /// from counting.
  static let apiKey: NSRegularExpression = {
    let start = #"(?<![A-Za-z0-9_\-])"#
    let formats = [
      #"(?:AKIA|ASIA)[0-9A-Z]{16}(?![0-9A-Z])"#,  // AWS access key id
      #"(?i:aws_secret_access_key)\s*[=:]\s*["']?[A-Za-z0-9/+]{40}"#,  // AWS secret
      #"gh[pousr]_[A-Za-z0-9]{36,}"#,  // GitHub
      #"github_pat_[A-Za-z0-9_]{40,}"#,  // GitHub fine-grained
      #"glpat-[A-Za-z0-9_\-]{20,}"#,  // GitLab
      #"xox[abposr]-[A-Za-z0-9\-]{10,}"#,  // Slack token
      #"hooks\.slack\.com/services/T[A-Za-z0-9]+/B[A-Za-z0-9]+/[A-Za-z0-9]{20,}"#,  // Slack webhook
      #"(?:sk|rk)_(?:live|test)_[A-Za-z0-9]{20,}"#,  // Stripe secret, restricted
      #"whsec_[A-Za-z0-9]{32,}"#,  // Stripe webhook secret
      #"sk-(?=[A-Za-z0-9_\-]*[0-9])[A-Za-z0-9_\-]{32,}"#,  // OpenAI, Anthropic
      #"AIza[0-9A-Za-z_\-]{35}"#,  // Google API key
      #"npm_[A-Za-z0-9]{36,}"#,  // npm
      #"hf_[A-Za-z0-9]{34,}"#,  // Hugging Face
      #"SG\.[A-Za-z0-9_\-]{22}\.[A-Za-z0-9_\-]{43}"#,  // SendGrid
      #"eyJ[A-Za-z0-9_\-]{10,}\.eyJ[A-Za-z0-9_\-]{10,}\.[A-Za-z0-9_\-]{10,}"#,  // JWT
      #"(?i:bearer)\s+(?=[A-Za-z0-9._~+/\-]*[0-9])[A-Za-z0-9._~+/\-]{20,}"#,  // Bearer header
    ]
    return regex(start + "(?:" + formats.joined(separator: "|") + ")")
  }()

  // MARK: .env secrets

  /// A `.env` line: `NAME=value` at the start of a line, no spaces around
  /// `=`, optionally after `export `. Code (`token = get()`, indented
  /// keyword arguments) does not have this shape.
  static let envLine = regex(
    #"^(?:export[ \t]+)?([A-Za-z_][A-Za-z0-9_]*)=([^\r\n]*)$"#, options: [.anchorsMatchLines])

  /// Name parts that mark a secret on their own. Whole parts only, so
  /// `TOKENIZER` does not count.
  static let secretNameParts: Set<String> = [
    "SECRET", "SECRETS", "TOKEN", "TOKENS", "PASSWORD", "PASSWORDS", "PASSWD", "PWD",
    "PASSPHRASE", "CREDENTIAL", "CREDENTIALS", "APIKEY", "SECRETKEY", "ACCESSKEY", "PRIVATEKEY",
  ]
  /// `KEY` marks a secret (`STRIPE_KEY`) unless another part says it is a
  /// lookup key or points at one (`SORT_KEY`, `KEY_ID`, `KEY_FILE`). A
  /// whole part only, so `MONKEY` and `KEYBOARD` do not count.
  static let keyNamePart = "KEY"
  static let lookupKeyNameParts: Set<String> = [
    "SORT", "PRIMARY", "FOREIGN", "CACHE", "PARTITION", "PATH", "FILE", "ID", "NAME",
  ]
  /// Name parts that mark a value meant to be public (`NEXT_PUBLIC_…`,
  /// Stripe's publishable key).
  static let publicNameParts: Set<String> = ["PUBLIC", "PUBLISHABLE"]

  /// Values shorter than this are taken as placeholders. Six keeps
  /// `hunter2` and drops `abc`, `none`, `true`.
  static let minimumSecretLength = 6

  static let pathPrefixes = ["~/", "./", "../"]

  /// A path names where a secret is, not the secret (`KEY_PATH=/etc/…`,
  /// `PWD=/Users/…` in shell output). An absolute path needs a second `/`
  /// and no `+` or `=`: one base64 value in 64 starts with `/`, and those
  /// two signs only base64 has (S4 review round 2).
  static func looksLikePath(_ value: String) -> Bool {
    if pathPrefixes.contains(where: value.hasPrefix) { return true }
    guard value.hasPrefix("/") else { return false }
    return value.dropFirst().contains("/") && !value.contains("+") && !value.contains("=")
  }

  static let placeholderWords = [
    "changeme", "change_me", "change-me", "placeholder", "example", "redacted",
  ]

  /// `scheme://user:password@host`: a connection string with a password.
  static let urlWithPassword = regex(#"^[A-Za-z][A-Za-z0-9+.\-]*://[^/\s:@]+:[^/\s@]+@"#)

  static func hasEnvSecret(_ text: String, range: NSRange) -> Bool {
    guard text.contains("=") else { return false }
    for match in envLine.matches(in: text, range: range) {
      guard let nameRange = Range(match.range(at: 1), in: text),
        let valueRange = Range(match.range(at: 2), in: text)
      else { continue }
      let value = unquoted(String(text[valueRange]))
      guard looksReal(value) else { continue }
      if namesSecret(String(text[nameRange])) { return true }
      let whole = NSRange(value.startIndex..., in: value)
      if urlWithPassword.firstMatch(in: value, range: whole) != nil { return true }
    }
    return false
  }

  /// Splits `clientSecret` and `CLIENT_SECRET` alike into `CLIENT`, `SECRET`.
  static func namesSecret(_ name: String) -> Bool {
    var spaced = ""
    var previous: Character?
    for character in name {
      if let previous, previous.isLowercase || previous.isNumber, character.isUppercase {
        spaced.append("_")
      }
      spaced.append(character)
      previous = character
    }
    let parts = Set(spaced.uppercased().split(separator: "_").map(String.init))
    guard parts.isDisjoint(with: publicNameParts) else { return false }
    if !parts.isDisjoint(with: secretNameParts) { return true }
    return parts.contains(keyNamePart) && parts.isDisjoint(with: lookupKeyNameParts)
  }

  /// The value without quotes, and without a trailing ` # comment` when it
  /// is not quoted (dotenv rules). `KEY= # note` is an empty value.
  static func unquoted(_ raw: String) -> String {
    let value = raw.trimmingCharacters(in: .whitespaces)
    if value.hasPrefix("#") { return "" }
    for quote in ["\"", "'"] where value.count >= 2 && value.hasPrefix(quote) {
      let inside = value.dropFirst()
      if let close = inside.firstIndex(of: Character(quote)) {
        return String(inside[..<close])
      }
    }
    if let comment = value.range(of: " #") {
      return String(value[..<comment.lowerBound]).trimmingCharacters(in: .whitespaces)
    }
    return value
  }

  static func looksReal(_ value: String) -> Bool {
    guard value.count >= minimumSecretLength else { return false }
    if value.hasPrefix("$") || value.hasPrefix("{{") { return false }
    if looksLikePath(value) { return false }
    if value.hasPrefix("<") && value.hasSuffix(">") { return false }
    if Set(value).count == 1 { return false }
    let lower = value.lowercased()
    if lower.hasPrefix("your") { return false }
    return !placeholderWords.contains { lower.contains($0) }
  }

  // MARK: Card numbers

  /// 13 to 19 digits in a row, or in the group shapes cards are printed in
  /// (4-4-4-4 with an optional last group of 1 to 3, 4-6-4, 4-6-5) with one
  /// kind of separator, a space or a dash. Never part of a longer digit
  /// run. A list of small numbers (`2 3 4 … 13`) is not a card shape.
  ///
  /// The first digit is 2 to 6: every major network (Mastercard 2/5, Amex
  /// and Diners 3, Visa 4, Discover and UnionPay 6). That keeps out
  /// timestamps in milliseconds (1…) and many long ids.
  static let cardCandidate = regex(
    #"(?<![0-9])[2-6][0-9]{3}"#
      + #"(?:[0-9]{9,15}|([ \-])[0-9]{4}\1[0-9]{4}\1[0-9]{4}(?:\1[0-9]{1,3})?|([ \-])[0-9]{6}\2[0-9]{4,5})"#
      + #"(?![0-9])"#)

  /// The only cards that start with 2 are Mastercard 2221 to 2720. Without
  /// this, every 20xx date-time stamp (`20241207172830_create_users.rb`)
  /// would reach the Luhn check and one in ten would be dropped.
  static let twoSeriesRange = 2221...2720

  static func hasCardNumber(_ text: String, range: NSRange) -> Bool {
    for match in cardCandidate.matches(in: text, range: range) {
      guard let found = Range(match.range, in: text) else { continue }
      let digits = String(text[found].filter(\.isNumber))
      if digits.hasPrefix("2"), let prefix = Int(digits.prefix(4)),
        !twoSeriesRange.contains(prefix)
      {
        continue
      }
      if Set(digits).count > 1 && passesLuhn(digits) { return true }
    }
    return false
  }

  /// The Luhn check every card number passes. Random digit strings pass it
  /// one time in ten, so it is used together with the shape check above.
  static func passesLuhn(_ digits: String) -> Bool {
    var sum = 0
    for (index, character) in digits.reversed().enumerated() {
      guard let digit = character.wholeNumberValue else { return false }
      if index.isMultiple(of: 2) {
        sum += digit
      } else {
        let doubled = digit * 2
        sum += doubled > 9 ? doubled - 9 : doubled
      }
    }
    return sum.isMultiple(of: 10)
  }

  // MARK: Helpers

  /// Patterns are constants, covered by the table tests, so a pattern that
  /// does not compile fails every test run, not a user's copy.
  static func regex(
    _ pattern: String, options: NSRegularExpression.Options = []
  ) -> NSRegularExpression {
    do {
      return try NSRegularExpression(pattern: pattern, options: options)
    } catch {
      fatalError("SensitiveContent: a built-in pattern does not compile")
    }
  }
}
