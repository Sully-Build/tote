import Testing

@testable import ToteCore

/// Pattern checks on copied text (BUILD_PLAN S4): one row per pattern, plus
/// near-misses that must be kept.
///
/// Token-shaped samples are built at run time from pieces, so no literal in
/// this file looks like a real secret to a secret scanner. None of them is a
/// real credential.
@Suite struct SensitiveContentTests {
  /// `n` characters of a fake token body: letters and digits, mixed case.
  static func body(_ n: Int) -> String {
    String(String(repeating: "a1B2c3D4e5", count: n / 10 + 1).prefix(n))
  }

  static let begin = "-----" + "BEGIN"
  static let end = "-----" + "END"

  // MARK: Card numbers (Luhn)

  static let cardCases: [(String, String, SensitivePattern?)] = [
    ("Visa test number", "4111111111111111", .cardNumber),
    ("Visa, spaces", "4111 1111 1111 1111", .cardNumber),
    ("Visa, dashes", "4111-1111-1111-1111", .cardNumber),
    ("Mastercard test number", "5555 5555 5555 4444", .cardNumber),
    ("Amex test number, 15 digits", "3782 822463 10005", .cardNumber),
    ("Visa 13 digits", "4222222222222", .cardNumber),
    ("19 digits", "6011 0009 9013 9424 009", .cardNumber),
    ("19 digits, Luhn fails", "6011 0009 9013 9424 000", nil),
    ("in a sentence", "my card is 4111 1111 1111 1111, exp 12/29", .cardNumber),
    ("Mastercard 2-series", "2223003122003222", .cardNumber),
    // Near-misses.
    ("one digit off: Luhn fails", "4111111111111112", nil),
    ("12 digits", "411111111116", nil),
    ("inside a longer digit run", "94111111111111111", nil),
    ("followed by more digits", "41111111111111119", nil),
    ("starts with 1 (a timestamp in ms)", "1733500000000", nil),
    ("starts with 9 (Luhn-valid)", "9111111111111110", nil),
    ("all the same digit (Luhn-valid)", "6666666666666", nil),
    ("all zeros", "0000 0000 0000 0000", nil),
    ("phone number", "+1 415 555 2671", nil),
    ("two spaces between groups", "4111  1111  1111  1111", nil),
    ("dotted number", "4111.1111.1111.1111", nil),
    ("short numbers", "order 4111, line 1111, total 1111", nil),
    // Review round 1: date-time stamps start with 20, but 2-series cards are
    // only Mastercard 2221 to 2720.
    ("Rails migration name", "20241207172830_create_users.rb", nil),
    ("file name with a date-time", "backup-2024-12-07-17-28-30.tar", nil),
    ("2-prefix outside 2221-2720", "2000000000000006", nil),  // Luhn-valid
    ("2-series lower edge", "2221000000000009", .cardNumber),
    ("2-series upper edge", "2720999999999996", .cardNumber),
    // Separators only between card-shaped groups.
    ("list of small numbers", "2 3 4 5 6 7 8 9 10 11 12 13", nil),
    ("groups not in a card shape", "41 11 11 11 11 11 11 11", nil),
    ("mixed separators", "4111-1111 1111-1111", nil),
  ]

  @Test(arguments: cardCases)
  func cardNumbers(name: String, text: String, expected: SensitivePattern?) {
    #expect(SensitiveContent.firstMatch(in: text) == expected, "\(name)")
  }

  @Test(arguments: [
    ("4111111111111111", true), ("4111111111111112", false), ("5555555555554444", true),
    ("378282246310005", true), ("79927398713", true), ("79927398710", false),
  ])
  func luhn(digits: String, valid: Bool) {
    #expect(SensitiveContent.passesLuhn(digits) == valid)
  }

  // MARK: Private keys

  static let keyCases: [(String, String, SensitivePattern?)] = [
    ("PKCS#8", begin + " PRIVATE KEY-----\nMIIE...\n" + end + " PRIVATE KEY-----", .privateKey),
    ("RSA", begin + " RSA PRIVATE KEY-----\nMIIE...", .privateKey),
    ("EC", begin + " EC PRIVATE KEY-----", .privateKey),
    ("DSA", begin + " DSA PRIVATE KEY-----", .privateKey),
    ("OpenSSH", begin + " OPENSSH PRIVATE KEY-----\nb3BlbnNzaC1rZXk...", .privateKey),
    ("encrypted", begin + " ENCRYPTED PRIVATE KEY-----", .privateKey),
    ("PGP", begin + " PGP PRIVATE KEY BLOCK-----", .privateKey),
    ("PuTTY", "PuTTY-User-Key-File-3: ssh-ed25519\nEncryption: none", .privateKey),
    ("inside other text", "here it is:\n" + begin + " OPENSSH PRIVATE KEY-----\n...", .privateKey),
    // Near-misses.
    ("public key", begin + " PUBLIC KEY-----\nMIIB...", nil),
    ("RSA public key", begin + " RSA PUBLIC KEY-----", nil),
    ("certificate", begin + " CERTIFICATE-----\nMIID...", nil),
    ("PGP public key", begin + " PGP PUBLIC KEY BLOCK-----", nil),
    ("SSH public key line", "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIB user@host", nil),
    ("words only", "Never paste your RSA private key into chat.", nil),
    ("header without dashes", "BEGIN OPENSSH PRIVATE KEY", nil),
  ]

  @Test(arguments: keyCases)
  func privateKeys(name: String, text: String, expected: SensitivePattern?) {
    #expect(SensitiveContent.firstMatch(in: text) == expected, "\(name)")
  }

  // MARK: API keys and tokens

  static let apiCases: [(String, String, SensitivePattern?)] = [
    ("AWS access key id", "AKIA" + "Q3EXAMPLE7KEY4ID", .apiKey),
    ("AWS temporary key id", "ASIA" + "Q3EXAMPLE7KEY4ID", .apiKey),
    (
      "AWS secret in credentials file",
      "[default]\naws_secret_access_key = " + String(body(36)) + "/+ab", .apiKey
    ),
    ("GitHub personal token", "ghp_" + body(36), .apiKey),
    ("GitHub OAuth token", "gho_" + body(36), .apiKey),
    ("GitHub app token", "ghs_" + body(36), .apiKey),
    ("GitHub fine-grained token", "github_pat_" + body(22) + "_" + body(59), .apiKey),
    ("GitLab token", "glpat-" + body(20), .apiKey),
    ("Slack bot token", "xoxb-" + "1234567890-" + body(24), .apiKey),
    (
      "Slack webhook", "https://hooks.slack.com/services/" + "T0001ABCD/B0002EFGH/" + body(24),
      .apiKey
    ),
    ("Stripe secret key", "sk_" + "live_" + body(24), .apiKey),
    ("Stripe test key", "sk_" + "test_" + body(24), .apiKey),
    ("Stripe restricted key", "rk_" + "live_" + body(24), .apiKey),
    ("Stripe webhook secret", "whsec_" + body(32), .apiKey),
    ("OpenAI key", "sk-" + "proj-" + body(48), .apiKey),
    ("Anthropic key", "sk-" + "ant-api03-" + body(80), .apiKey),
    ("Google API key", "AIza" + body(35), .apiKey),
    ("npm token", "npm_" + body(36), .apiKey),
    ("Hugging Face token", "hf_" + body(34), .apiKey),
    ("SendGrid key", "SG." + body(22) + "." + body(43), .apiKey),
    ("JWT", "eyJ" + "hbGciOiJIUzI1NiJ9" + ".eyJ" + "zdWIiOiIxMjM0In0" + "." + body(43), .apiKey),
    ("Bearer header", "curl -H 'Authorization: Bearer " + body(40) + "' https://x.test", .apiKey),
    ("token in a sentence", "use " + "ghp_" + body(36) + " for the deploy", .apiKey),
    // Near-misses.
    ("AWS id too short", "AKIA" + "Q3EXAMPLE7KEY4", nil),
    ("AWS id in a longer word", "XAKIA" + "Q3EXAMPLE7KEY4IDX", nil),
    ("GitHub prefix, too short", "ghp_" + body(12), nil),
    ("Stripe publishable key", "pk_" + "live_" + body(24), nil),
    ("sk- word", "pip install scikit-learn sk-learn", nil),
    ("sk- slug without digits", "sk-" + "some-long-branch-name-for-the-feature", nil),
    ("task- id", "task-" + body(40), nil),
    ("Google prefix, too short", "AIza" + body(20), nil),
    ("bearer in prose", "Bearer tokens are described in RFC 6750.", nil),
    ("one JWT part", "eyJ" + "hbGciOiJIUzI1NiJ9", nil),
    ("git commit sha", "commit 9fceb02d0ae598e95dc970b74767f19372d61af8", nil),
    ("UUID", "id 123e4567-e89b-12d3-a456-426614174000", nil),
    ("Slack channel link", "https://example.slack.com/archives/C0123ABCD", nil),
  ]

  @Test(arguments: apiCases)
  func apiKeys(name: String, text: String, expected: SensitivePattern?) {
    #expect(SensitiveContent.firstMatch(in: text) == expected, "\(name)")
  }

  // MARK: .env secrets

  static let envCases: [(String, String, SensitivePattern?)] = [
    ("secret", "SESSION_SECRET=s3cr3t-value", .envSecret),
    ("token", "PORT=3000\nAUTH_TOKEN=abc123def456\nDEBUG=1", .envSecret),
    ("password", "DB_PASSWORD=hunter2", .envSecret),
    ("passwd", "SMTP_PASSWD=hunter22", .envSecret),
    ("API key", "MAPS_API_KEY=k9f8g7h6j5", .envSecret),
    ("key last", "OPENAI_KEY=k9f8g7h6j5", .envSecret),
    ("credentials", "GOOGLE_CREDENTIALS=c9f8g7h6j5", .envSecret),
    ("export", "export CLIENT_SECRET=s3cr3t-value", .envSecret),
    ("double quotes", "JWT_SECRET=\"two words here\"", .envSecret),
    ("single quotes", "JWT_SECRET='s3cr3t-value'", .envSecret),
    ("camelCase key", "clientSecret=s3cr3t-value", .envSecret),
    ("lowercase key", "api_key=k9f8g7h6j5", .envSecret),
    ("Windows line ends", "PORT=3000\r\nDB_PASSWORD=hunter22\r\n", .envSecret),
    ("inline comment", "DB_PASSWORD=hunter22 # prod", .envSecret),
    (
      "URL with a password", "DATABASE_URL=postgres://app:pa55word@db.internal:5432/app", .envSecret
    ),
    // Near-misses.
    ("no secret in the names", "PORT=3000\nNODE_ENV=production\nLOG_LEVEL=debug", nil),
    ("empty value", "DB_PASSWORD=", nil),
    ("empty quotes", "DB_PASSWORD=\"\"", nil),
    ("short value", "DB_PASSWORD=abc", nil),
    ("reference", "DB_PASSWORD=${VAULT_DB_PASSWORD}", nil),
    ("shell reference", "DB_PASSWORD=$DB_PASSWORD", nil),
    ("angle placeholder", "API_KEY=<your-api-key>", nil),
    ("your- placeholder", "API_KEY=your-api-key-here", nil),
    ("changeme", "DB_PASSWORD=changeme", nil),
    ("stars", "DB_PASSWORD=********", nil),
    ("x placeholder", "API_KEY=xxxxxxxxxxxx", nil),
    ("template", "API_KEY={{ api_key }}", nil),
    ("public key name", "NEXT_PUBLIC_SUPABASE_ANON_KEY=k9f8g7h6j5", nil),
    ("publishable key name", "STRIPE_PUBLISHABLE_KEY=k9f8g7h6j5", nil),
    ("word inside a longer name", "TOKENIZER=whitespace-v2", nil),
    ("key inside a word", "MONKEY_NAME=george-the-monkey", nil),
    ("code with spaces", "password = request.form['password']", nil),
    ("indented argument", "    password=settings.DB_PASSWORD,", nil),
    ("const declaration", "const token = await getToken()", nil),
    ("comment line", "# DB_PASSWORD=hunter22", nil),
    ("URL without a password", "DATABASE_URL=postgres://db.internal:5432/app", nil),
    ("prose", "Set the password in the settings page.", nil),
    // Review round 1: paths are not secrets.
    ("PWD in shell output", "PWD=/Users/me/dev/project", nil),
    ("key path in home", "SSH_KEY_PATH=~/.ssh/id_ed25519", nil),
    ("key path absolute", "KEY_PATH=/etc/ssl/server.key", nil),
    ("relative path", "TOKEN_FILE=./secrets/token.txt", nil),
    ("parent path", "SECRET_DIR=../shared/secrets", nil),
    // S4 review round 2: 1 in 64 base64 values starts with "/"; it is a
    // secret unless it looks like a path (a second "/", no "+" or "=").
    ("base64 secret starting with a slash", "CLIENT_SECRET=/k9Fz+abQ7xWm2Lp", .envSecret),
    ("base64 secret with one slash", "CLIENT_SECRET=/k9FzabQ7xWm2Lp", .envSecret),
    ("base64 secret with padding", "CLIENT_SECRET=/k9F/zabQ7xWm2L==", .envSecret),
    ("PWD part with a real value", "DB_PWD=hunter22", .envSecret),
    // Comments after an empty or short value.
    ("empty value then a comment", "API_TOKEN= # fill in later", nil),
    ("short value then a long comment", "API_TOKEN=abc # a long comment here", nil),
    ("value then a comment", "API_TOKEN=k9f8g7h6j5 # prod", .envSecret),
    // KEY that names a lookup key, not a secret.
    ("sort key", "SORT_KEY=created_at", nil),
    ("cache key", "CACHE_KEY=user_profile", nil),
    ("primary key", "PRIMARY_KEY=account_id", nil),
    ("partition key", "PARTITION_KEY=tenant_id", nil),
    ("foreign key", "FOREIGN_KEY=owner_ref", nil),
    ("key id", "SIGNING_KEY_ID=key-2024-01", nil),
    ("key name", "KMS_KEY_NAME=prod-signing", nil),
    ("key file", "KEY_FILE=server-key.pem", nil),
    ("secret word still wins", "CACHE_SECRET=s3cr3t-value", .envSecret),
  ]

  @Test(arguments: envCases)
  func envSecrets(name: String, text: String, expected: SensitivePattern?) {
    #expect(SensitiveContent.firstMatch(in: text) == expected, "\(name)")
  }

  // MARK: Everyday text that must be kept

  static let everyday: [String] = [
    "",
    "Hello, world",
    "https://github.com/Sully-Build/tote/pull/12",
    "func main() { print(\"hi\") }",
    "{\"id\": 42, \"name\": \"tote\"}",
    "Error: ENOENT: no such file or directory, open '/tmp/x'",
    "東京で会いましょう",
    "#ff8800",
    "2026-12-07T10:00:00Z",
    "npm install @sully-build/tote",
  ]

  @Test(arguments: everyday)
  func everydayTextIsKept(text: String) {
    #expect(SensitiveContent.firstMatch(in: text) == nil)
  }
}
