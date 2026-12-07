import Foundation

/// A kind of secret the pattern checks look for. The name is what gets
/// logged; the matched text never is (AGENTS.md rule 7).
public enum SensitivePattern: String, CaseIterable, Sendable {
  case cardNumber
  case privateKey
  case apiKey
  case envSecret
}

/// The pattern checks on copied text (BUILD_PLAN S4).
public enum SensitiveContent {
  public static func firstMatch(in text: String) -> SensitivePattern? {
    text.contains("PRIVATE KEY-----") ? .privateKey : nil
  }
}
