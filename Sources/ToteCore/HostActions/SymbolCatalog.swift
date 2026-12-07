import AppKit

/// Which SF Symbol names this Mac can draw. A host names the symbol for its
/// card button (item R1), and it may name one that only a newer macOS has,
/// or misspell one. Behind a protocol so the rule "no picture, no button"
/// is tested with a fake (AGENTS.md rule 2).
public protocol SymbolCatalog: Sendable {
  func has(symbol name: String) -> Bool
}

/// The real catalog: AppKit's SF Symbols on this Mac. Draws nothing and
/// reads no clipboard, screen or keyboard.
public struct SystemSymbolCatalog: SymbolCatalog {
  public init() {}

  public func has(symbol name: String) -> Bool {
    !name.isEmpty && NSImage(systemSymbolName: name, accessibilityDescription: nil) != nil
  }
}
