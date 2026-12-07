import Foundation

/// A kind of secret the pattern checks look for. The name is what gets
/// logged; the matched text never is (AGENTS.md rule 7).
public enum SensitivePattern: String, CaseIterable, Sendable {
  case cardNumber
  case privateKey
  case apiKey
  case envSecret
}
